// This function is part of the NMSM Pipeline, see file for full license.
//
// Performs inverse dynamics with OpenMP and calculates other modeled
// values for Treatment Optimization.
//
//   inverseDynamicsModeledValues(modelFileName)  loads one model per thread
//   [idLoads, angularMomentum, metabolicCost, massCenterVelocity, ...
//       bodyOrientations, bodyAngularVelocities, hindfootKinematics] = ...
//       inverseDynamicsModeledValues(time, q, qDot, qDDot, ...
//       coordinateNames, controls, muscleActivations, orientationBodies, ...
//       angularVelocityBodies, computeAngularMomentum, ...
//       computeMetabolicCost, computeBodyOrientation, ...
//       computeBodyAngularVelocity, hindfootBodies, hindfootIsLeft, ...
//       computeHindfootKinematics)
//
// The first 13 arguments and 6 outputs are those of
// inverseDynamicsBasedModeledValuesMexWindows.cpp. The last 3 arguments are
// optional. hindfootKinematics is numPts x 12 per hindfoot body, in the
// order of the shadow foot ground joint coordinates:
//   [rotation1..3, translation1..3, rotation1..3 rates, translation1..3
//    rates]
// with the rotations in the Ground Contact Personalization sequence (Y-X-Z
// for a right foot, (-Y)-(-X)-Z for a left foot), matching
// calcHindfootJointAngles.m and calcHindfootJointAngleRates.m.

// ----------------------------------------------------------------------- //
// The NMSM Pipeline is a toolkit for model personalization and treatment  //
// optimization of neuromusculoskeletal models through OpenSim. See        //
// nmsm.rice.edu and the NOTICE file for more information. The             //
// NMSM Pipeline is developed at Rice University and supported by the US   //
// National Institutes of Health (R01 EB030520).                           //
//                                                                         //
// Copyright (c) 2026 Rice University and the Authors                      //
// Author(s): Marleny Vega, Robert Salati                                  //
//                                                                         //
// Licensed under the Apache License, Version 2.0 (the "License");         //
// you may not use this file except in compliance with the License.        //
// You may obtain a copy of the License at                                 //
// http://www.apache.org/licenses/LICENSE-2.0.                             //
//                                                                         //
// Unless required by applicable law or agreed to in writing, software     //
// distributed under the License is distributed on an "AS IS" BASIS,       //
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or         //
// implied. See the License for the specific language governing            //
// permissions and limitations under the License.                          //
// ----------------------------------------------------------------------- //

#include "mex.h"
#include <OpenSim/OpenSim.h>
#include <InverseDynamicsSolver.h>
#include <omp.h>
#include <cmath>
#include <iostream>
#include <sstream>
#include <vector>
#include "MexCoordinateIndices.h"

using namespace OpenSim;
using namespace SimTK;
using namespace std;
#define NTHREADS 20

static Model* osimModel[NTHREADS];
static State* osimState[NTHREADS];
static InverseDynamicsSolver* idSolver[NTHREADS];
static bool modelIsLoaded = false;

void ClearMemory(void) {
    for (int i = 0; i < NTHREADS; i++) {
        delete idSolver[i];  // references the model, so goes first
        idSolver[i] = nullptr;
        delete osimModel[i];
        osimModel[i] = nullptr;
    }
    modelIsLoaded = false;
    mexPrintf("Cleared memory from inverseDynamicsModeledValues mex file.\n");
}

void loadModel(const mxArray* fileName) {
    if (modelIsLoaded) {
        ClearMemory();
    }
    char* name = mxArrayToString(fileName);
    if (name == nullptr) {
        mexErrMsgTxt("The model file name must be a char array.");
    }
    string modelName(name);
    mxFree(name);
    streambuf* oldCoutStreamBuf = cout.rdbuf();
    ostringstream strCout;
    cout.rdbuf(strCout.rdbuf());
    for (int i = 0; i < NTHREADS; i++) {
        osimModel[i] = new Model(modelName);
        osimState[i] = &osimModel[i]->initSystem();
        idSolver[i] = new InverseDynamicsSolver(*osimModel[i]);
    }
    cout.rdbuf(oldCoutStreamBuf);
    if (osimState[0]->getNQ() != osimState[0]->getNU()) {
        ClearMemory();
        mexErrMsgTxt("inverseDynamicsModeledValues requires a model with as "
            "many generalized coordinates as speeds (no quaternions).");
    }
    modelIsLoaded = true;
}

bool flagIsSet(int nrhs, const mxArray* prhs[], int index) {
    return nrhs > index && !mxIsEmpty(prhs[index]) &&
        mxGetScalar(prhs[index]) > 0.5;
}

double atan2Rate(double y, double x, double yDot, double xDot) {
    return (x * yDot - y * xDot) / (x * x + y * y);
}

// Same formulas as calcHindfootJointAngles.m and
// calcHindfootJointAngleRates.m, for one rotation matrix (body to ground)
void hindfootAnglesAndRates(const Mat33& R, const Mat33& RDot, bool isLeft,
        double angles[3], double rates[3]) {
    double R13 = R(0, 2), R33 = R(2, 2), R23 = R(1, 2);
    double R21 = R(1, 0), R22 = R(1, 1);
    double R13Dot = RDot(0, 2), R33Dot = RDot(2, 2), R23Dot = RDot(1, 2);
    double R21Dot = RDot(1, 0), R22Dot = RDot(1, 1);
    if (isLeft) {
        R13 = -R13;
        R13Dot = -R13Dot;
    } else {
        R23 = -R23;
        R23Dot = -R23Dot;
    }
    const double s = sqrt(R13 * R13 + R33 * R33);
    const double sDot = (R13 * R13Dot + R33 * R33Dot) / s;
    angles[0] = atan2(R13, R33);
    angles[1] = atan2(R23, s);
    angles[2] = atan2(R21, R22);
    rates[0] = atan2Rate(R13, R33, R13Dot, R33Dot);
    rates[1] = atan2Rate(R23, s, R23Dot, sDot);
    rates[2] = atan2Rate(R21, R22, R21Dot, R22Dot);
}

void mexFunction(int nlhs, mxArray* plhs[], int nrhs, const mxArray* prhs[]) {
    mexAtExit(ClearMemory);
    if (nrhs == 1) {
        loadModel(prhs[0]);
        return;
    }
    if (nrhs < 13) {
        mexErrMsgTxt("inverseDynamicsModeledValues takes 1 or 13 to 16 "
            "arguments.");
    }
    if (!modelIsLoaded) {
        mexErrMsgTxt("!!!No OpenSim model has been loaded!!!\n");
    }

    const mwSize numPts = mxGetM(prhs[0]);
    const int numControls = (int) mxGetN(prhs[5]);
    const int numMuscles = (int) mxGetN(prhs[6]);
    const int numCoords = osimState[0]->getNQ();
    const double* time = mxGetPr(prhs[0]);
    const double* q = mxGetPr(prhs[1]);
    const double* qDot = mxGetPr(prhs[2]);
    const double* qDDot = mxGetPr(prhs[3]);
    const double* controls = mxGetPr(prhs[5]);
    const double* muscleActivations = mxGetPr(prhs[6]);
    const double* orientationBodies = mxGetPr(prhs[7]);
    const int numOrientationBodies = (int) mxGetN(prhs[7]);
    const double* angularVelocityBodies = mxGetPr(prhs[8]);
    const int numAngularVelocityBodies = (int) mxGetN(prhs[8]);
    const bool computeAngularMomentum = flagIsSet(nrhs, prhs, 9);
    const bool computeMetabolicCost = flagIsSet(nrhs, prhs, 10);
    const bool computeBodyOrientation = flagIsSet(nrhs, prhs, 11);
    const bool computeBodyAngularVelocity = flagIsSet(nrhs, prhs, 12);
    const bool computeHindfoot = flagIsSet(nrhs, prhs, 15);
    const double* hindfootBodies = computeHindfoot ? mxGetPr(prhs[13]) : nullptr;
    const double* hindfootIsLeft = computeHindfoot ? mxGetPr(prhs[14]) : nullptr;
    const int numHindfoot = computeHindfoot ? (int) mxGetN(prhs[13]) : 0;

    // Main thread only: resolve coordinate names to state indices
    const CoordinateIndices coordinates =
        resolveCoordinateIndices(prhs[4], *osimModel[0], *osimState[0]);
    const int numLabels = (int) coordinates.qIndex.size();
    // Qs that no label sets keep the original acceleration matching by
    // value. This gives a coupled coordinate missing from the data (e.g.
    // knee_angle_r_beta, equal to knee_angle_r) the acceleration of the
    // coordinate it matches.
    vector<bool> isListed(numCoords, false);
    for (int k = 0; k < numLabels; k++) {
        isListed[coordinates.qIndex[k]] = true;
    }
    vector<int> unlistedQs;
    for (int j = 0; j < numCoords; j++) {
        if (!isListed[j]) {
            unlistedQs.push_back(j);
        }
    }

    plhs[0] = mxCreateDoubleMatrix(numPts, numCoords, mxREAL);
    double* idLoads = mxGetPr(plhs[0]);
    plhs[1] = mxCreateDoubleMatrix(numPts, 3, mxREAL);
    double* angularMomentum = mxGetPr(plhs[1]);
    plhs[2] = mxCreateDoubleMatrix(numPts, 1, mxREAL);
    double* metabolicCost = mxGetPr(plhs[2]);
    plhs[3] = mxCreateDoubleMatrix(2, 1, mxREAL);
    double* massCenterVelocity = mxGetPr(plhs[3]);
    plhs[4] = mxCreateDoubleMatrix(numPts, 3 * numOrientationBodies, mxREAL);
    double* bodyOrientations = mxGetPr(plhs[4]);
    plhs[5] = mxCreateDoubleMatrix(numPts, 3 * numAngularVelocityBodies,
        mxREAL);
    double* bodyAngularVelocities = mxGetPr(plhs[5]);
    plhs[6] = mxCreateDoubleMatrix(numPts, 12 * numHindfoot, mxREAL);
    double* hindfootKinematics = mxGetPr(plhs[6]);

    #pragma omp parallel for num_threads(NTHREADS)
    for (int i = 0; i < (int) numPts; ++i) {
        const int thread = omp_get_thread_num();
        Model& model = *osimModel[thread];
        State& state = *osimState[thread];
        state.setTime(time[i]);
        Vector& stateQ = state.updQ();
        Vector& stateU = state.updU();
        for (int k = 0; k < numLabels; k++) {
            if (coordinates.locked[k]) {
                continue;
            }
            stateQ[coordinates.qIndex[k]] = matrixValue(q, numPts, i, k);
            stateU[coordinates.uIndex[k]] = matrixValue(qDot, numPts, i, k);
        }
        model.realizeVelocity(state);

        if (computeAngularMomentum) {
            const SpatialVec momentum = model.getMatterSubsystem()
                .calcSystemCentralMomentum(state);
            for (int j = 0; j < 3; j++) {
                angularMomentum[i + numPts * j] = momentum[0][j];
            }
        }
        if (i == 0) {
            massCenterVelocity[0] = model.calcMassCenterVelocity(state)[0];
        } else if (i == (int) numPts - 1) {
            massCenterVelocity[1] = model.calcMassCenterVelocity(state)[0];
        }

        Vector accelerations(numCoords, 0.0);
        for (int k = 0; k < numLabels; k++) {
            accelerations[coordinates.uIndex[k]] =
                matrixValue(qDDot, numPts, i, k);
        }
        const Vector& currentQ = state.getQ();
        for (int j : unlistedQs) {
            for (int k = 0; k < numLabels; k++) {
                if (abs(matrixValue(q, numPts, i, k) - currentQ[j]) <= 1e-6) {
                    accelerations[j] = matrixValue(qDDot, numPts, i, k);
                }
            }
        }

        Vector newControls(numControls, 0.0);
        for (int j = 0; j < numControls; j++) {
            newControls[j] = matrixValue(controls, numPts, i, j);
        }
        model.setControls(state, newControls);
        model.markControlsAsValid(state);
        model.realizeDynamics(state);

        const Vector loads = idSolver[thread]->solve(state, accelerations);
        for (int j = 0; j < numCoords; j++) {
            idLoads[i + numPts * j] = loads[j];
        }

        if (computeBodyOrientation) {
            for (int j = 0; j < numOrientationBodies; j++) {
                const Vec3 orientation = model.getBodySet()
                    .get((int) orientationBodies[j]).getRotationInGround(state)
                    .convertRotationToBodyFixedXYZ();
                for (int k = 0; k < 3; k++) {
                    bodyOrientations[i + numPts * (3 * j + k)] =
                        orientation[k];
                }
            }
        }
        if (computeBodyAngularVelocity) {
            for (int j = 0; j < numAngularVelocityBodies; j++) {
                const Vec3 angularVelocity = model.getBodySet()
                    .get((int) angularVelocityBodies[j])
                    .getAngularVelocityInGround(state);
                for (int k = 0; k < 3; k++) {
                    bodyAngularVelocities[i + numPts * (3 * j + k)] =
                        angularVelocity[k];
                }
            }
        }
        for (int j = 0; j < numHindfoot; j++) {
            const OpenSim::Body& body = model.getBodySet().get((int) hindfootBodies[j]);
            const Transform transform = body.getTransformInGround(state);
            const SpatialVec velocity = body.getVelocityInGround(state);
            const Mat33 R = transform.R().asMat33();
            const Mat33 RDot = crossMat(velocity[0]) * R;
            double angles[3];
            double rates[3];
            hindfootAnglesAndRates(R, RDot, hindfootIsLeft[j] > 0.5, angles,
                rates);
            const int column = 12 * j;
            for (int k = 0; k < 3; k++) {
                hindfootKinematics[i + numPts * (column + k)] = angles[k];
                hindfootKinematics[i + numPts * (column + 3 + k)] =
                    transform.p()[k];
                hindfootKinematics[i + numPts * (column + 6 + k)] = rates[k];
                hindfootKinematics[i + numPts * (column + 9 + k)] =
                    velocity[1][k];
            }
        }

        if (computeMetabolicCost) {
            for (int j = 0; j < numMuscles; j++) {
                model.getForceSet().getMuscles().get(j).setActivation(state,
                    matrixValue(muscleActivations, numPts, i, j));
            }
            model.realizeDynamics(state);
            model.equilibrateMuscles(state);
            metabolicCost[i] = model.getProbeSet().get(0)
                .getProbeOutputs(state).get(0);
        }
    }
}
