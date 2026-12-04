// This function is part of the NMSM Pipeline, see file for full license.
//
// Calculates the positions and velocities in ground of points fixed to
// model bodies, for many time points, with OpenMP. Same interface and
// output layout as PointKinematics.cpp:
//
//   pointKinematicsByBody(modelFileName)  loads one model per thread
//   [positions, velocities] = pointKinematicsByBody(time, q, qDot, ...
//       pointLocations, bodyIndices, coordinateNames)
//
// time is numPts x 1, q and qDot are numPts x numCoordinates (columns in
// coordinateNames order), pointLocations is 3 x numPoints (body frame),
// bodyIndices is 1 x numPoints (BodySet indices). positions and velocities
// are numPts x 3 x numPoints.
//
// Each body's transform and spatial velocity are read once per time point,
// and every point on it is calculated from them:
//   position = p + R * r,  velocity = v + w x (R * r)
// which is what SimbodyEngine::getPosition and getVelocity do per point.

// ----------------------------------------------------------------------- //
// The NMSM Pipeline is a toolkit for model personalization and treatment  //
// optimization of neuromusculoskeletal models through OpenSim. See        //
// nmsm.rice.edu and the NOTICE file for more information. The             //
// NMSM Pipeline is developed at Rice University and supported by the US   //
// National Institutes of Health (R01 EB030520).                           //
//                                                                         //
// Copyright (c) 2026 Rice University and the Authors                      //
// Author(s): Robert Salati                                                //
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
#include <omp.h>
#include <iostream>
#include <sstream>
#include <map>
#include <vector>
#include "MexCoordinateIndices.h"

using namespace OpenSim;
using namespace SimTK;
using namespace std;
// Ground Contact Personalization builds this file with -DNTHREADS=1 (see
// compileGcpPointKinematicsMex.m): its parallel workers are the only
// level of parallelism, and each loads one copy of the model.
#ifndef NTHREADS
#define NTHREADS 20
#endif

static Model* osimModel[NTHREADS];
static State* osimState[NTHREADS];
static bool modelIsLoaded = false;

void ClearMemory(void) {
    for (int i = 0; i < NTHREADS; ++i) {
        delete osimModel[i];
        osimModel[i] = nullptr;
    }
    modelIsLoaded = false;
    mexPrintf("Cleared memory from pointKinematicsByBody mex file.\n");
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
    for (int i = 0; i < NTHREADS; ++i) {
        osimModel[i] = new Model(modelName);
        osimState[i] = &osimModel[i]->initSystem();
    }
    cout.rdbuf(oldCoutStreamBuf);
    if (osimState[0]->getNQ() != osimState[0]->getNU()) {
        ClearMemory();
        mexErrMsgTxt("pointKinematicsByBody requires a model with as many "
            "generalized coordinates as speeds (no quaternions).");
    }
    modelIsLoaded = true;
}

void mexFunction(int nlhs, mxArray* plhs[], int nrhs, const mxArray* prhs[]) {
    mexAtExit(ClearMemory);
    if (nrhs == 1) {
        loadModel(prhs[0]);
        return;
    }
    if (nrhs != 6) {
        mexErrMsgTxt("pointKinematicsByBody takes 1 or 6 arguments.");
    }
    if (!modelIsLoaded) {
        mexErrMsgTxt("!!!No OpenSim model has been loaded!!!\n");
    }

    const mwSize numPts = mxGetM(prhs[0]);
    const mwSize numPoints = mxGetN(prhs[3]);
    const double* time = mxGetPr(prhs[0]);
    const double* q = mxGetPr(prhs[1]);
    const double* qDot = mxGetPr(prhs[2]);
    const double* pointLocations = mxGetPr(prhs[3]);
    const double* bodyIndices = mxGetPr(prhs[4]);

    // Main thread only: resolve coordinates and group points by body
    const CoordinateIndices coordinates =
        resolveCoordinateIndices(prhs[5], *osimModel[0], *osimState[0]);
    const int numLabels = (int) coordinates.qIndex.size();
    vector<int> bodies;
    vector<int> pointBody(numPoints);
    map<int, int> bodySlot;
    for (mwSize j = 0; j < numPoints; j++) {
        const int body = (int) bodyIndices[j];
        if (body < 0 || body >= osimModel[0]->getBodySet().getSize()) {
            mexErrMsgTxt("A body index is outside the model's BodySet.");
        }
        if (bodySlot.find(body) == bodySlot.end()) {
            bodySlot[body] = (int) bodies.size();
            bodies.push_back(body);
        }
        pointBody[j] = bodySlot[body];
    }
    const int numBodies = (int) bodies.size();

    mwSize dims[3] = {numPts, 3, numPoints};
    plhs[0] = mxCreateNumericArray(3, dims, mxDOUBLE_CLASS, mxREAL);
    plhs[1] = mxCreateNumericArray(3, dims, mxDOUBLE_CLASS, mxREAL);
    double* positions = mxGetPr(plhs[0]);
    double* velocities = mxGetPr(plhs[1]);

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

        vector<Transform> transforms(numBodies);
        vector<SpatialVec> spatialVelocities(numBodies);
        for (int b = 0; b < numBodies; b++) {
            const OpenSim::Body& body = model.getBodySet().get(bodies[b]);
            transforms[b] = body.getTransformInGround(state);
            spatialVelocities[b] = body.getVelocityInGround(state);
        }
        for (mwSize j = 0; j < numPoints; j++) {
            const int b = pointBody[j];
            const Vec3 local(pointLocations[3 * j], pointLocations[3 * j + 1],
                pointLocations[3 * j + 2]);
            const Vec3 offset = transforms[b].R() * local;
            const Vec3 position = transforms[b].p() + offset;
            const Vec3 velocity = spatialVelocities[b][1] +
                spatialVelocities[b][0] % offset;
            for (int k = 0; k < 3; k++) {
                positions[i + j * numPts * 3 + numPts * k] = position[k];
                velocities[i + j * numPts * 3 + numPts * k] = velocity[k];
            }
        }
    }
}
