// This file is part of the NMSM Pipeline, see file for full license.
//
// MEX wrapper of the Neural Control Personalization objective and
// 'magnitude' normalization constraint in NcpCost.h, which mirror
// computeNeuralControlCostFunction.m and nonlinearConstraints in
// computeNeuralControlOptimization.m.
//
// Usage:
//   cost = ncpModeledValuesMexWindows(data, values)
//   ceq = ncpModeledValuesMexWindows(data, values, normalizationTarget)
//   ncpModeledValuesMexWindows()   % frees the cached problem
// data is the struct made by prepareNcpMexData.m. It is parsed on the first
// call with a new data.key and cached, so later calls with the same key
// only read the design variables (each parallel worker keeps its own copy).
// Errors with identifier "nmsm:ncpMex:setup" mean the data is not supported
// (the MATLAB caller then uses the MATLAB implementation).
//
// ----------------------------------------------------------------------- %
// The NMSM Pipeline is a toolkit for model personalization and treatment  %
// optimization of neuromusculoskeletal models through OpenSim. See        %
// nmsm.rice.edu and the NOTICE file for more information. The             %
// NMSM Pipeline is developed at Rice University and supported by the US   %
// National Institutes of Health (R01 EB030520).                           %
//                                                                         %
// Copyright (c) 2021 Rice University and the Authors                      %
//                                                                         %
// Licensed under the Apache License, Version 2.0 (the "License");         %
// you may not use this file except in compliance with the License.        %
// You may obtain a copy of the License at                                 %
// http://www.apache.org/licenses/LICENSE-2.0.                             %
//                                                                         %
// Unless required by applicable law or agreed to in writing, software     %
// distributed under the License is distributed on an "AS IS" BASIS,       %
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or         %
// implied. See the License for the specific language governing            %
// permissions and limitations under the License.                          %
// ----------------------------------------------------------------------- %

#include "mex.h"
#include "NcpCost.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace {

std::unique_ptr<ncp::Evaluator> evaluator;
std::string evaluatorKey;

void clearMemory() {
    evaluator.reset();
    evaluatorKey.clear();
}

const mxArray* getField(const mxArray* data, const char* name) {
    const mxArray* field = mxGetField(data, 0, name);
    if (field == nullptr) {
        throw std::invalid_argument(std::string("data.") + name +
            " is missing");
    }
    return field;
}

ncp::Buffer getBuffer(const mxArray* array, const char* name) {
    if (mxIsEmpty(array)) return {};
    if (!mxIsDouble(array) || mxIsComplex(array) || mxIsSparse(array)) {
        throw std::invalid_argument(std::string("data.") + name +
            " must be a real full double array");
    }
    const double* values = mxGetDoubles(array);
    return ncp::Buffer(values, values + mxGetNumberOfElements(array));
}

ncp::Buffer getBuffer(const mxArray* data, const char* name, bool) {
    return getBuffer(getField(data, name), name);
}

double getScalar(const mxArray* data, const char* name) {
    const mxArray* field = getField(data, name);
    if (mxGetNumberOfElements(field) != 1 ||
            (!mxIsDouble(field) && !mxIsLogical(field))) {
        throw std::invalid_argument(std::string("data.") + name +
            " must be a scalar");
    }
    return mxGetScalar(field);
}

ncp::Index getCount(const mxArray* data, const char* name) {
    const double value = getScalar(data, name);
    if (!(value >= 0) || value != std::floor(value)) {
        throw std::invalid_argument(std::string("data.") + name +
            " must be a nonnegative integer");
    }
    return (ncp::Index)value;
}

std::vector<ncp::Index> getCounts(const mxArray* data, const char* name) {
    std::vector<ncp::Index> output;
    for (double value : getBuffer(data, name, true)) {
        if (!(value >= 0) || value != std::floor(value)) {
            throw std::invalid_argument(std::string("data.") + name +
                " must hold nonnegative integers");
        }
        output.push_back((ncp::Index)value);
    }
    return output;
}

std::vector<char> getMask(const mxArray* data, const char* name) {
    const mxArray* field = getField(data, name);
    std::vector<char> output(mxGetNumberOfElements(field));
    if (mxIsLogical(field)) {
        const mxLogical* values = mxGetLogicals(field);
        for (size_t i = 0; i < output.size(); ++i) output[i] = values[i] != 0;
    } else {
        ncp::Buffer values = getBuffer(field, name);
        for (size_t i = 0; i < output.size(); ++i) output[i] = values[i] != 0;
    }
    return output;
}

// Cell array of 1-based muscle index vectors -> 0-based groups
std::vector<std::vector<ncp::Index>> getGroups(const mxArray* data,
        const char* name) {
    const mxArray* field = getField(data, name);
    std::vector<std::vector<ncp::Index>> groups;
    if (mxIsEmpty(field)) return groups;
    if (!mxIsCell(field)) {
        throw std::invalid_argument(std::string("data.") + name +
            " must be a cell array");
    }
    for (size_t i = 0; i < mxGetNumberOfElements(field); ++i) {
        const mxArray* cell = mxGetCell(field, i);
        std::vector<ncp::Index> group;
        if (cell != nullptr) {
            for (double value : getBuffer(cell, name)) {
                if (value < 1 || value != std::floor(value)) {
                    throw std::invalid_argument(std::string("data.") + name +
                        " must hold positive integer indices");
                }
                group.push_back((ncp::Index)value - 1);
            }
        }
        groups.push_back(group);
    }
    return groups;
}

ncp::Problem parseProblem(const mxArray* data) {
    ncp::Problem p;
    p.numTrials = getCount(data, "numTrials");
    p.numPoints = getCount(data, "numPoints");
    p.numNodes = getCount(data, "numNodes");
    p.numMuscles = getCount(data, "numMuscles");
    p.numSynergies = getCount(data, "numSynergies");
    p.numJoints = getCount(data, "numJoints");
    p.groupNumSynergies = getCounts(data, "groupNumSynergies");
    p.groupNumMuscles = getCounts(data, "groupNumMuscles");
    p.fixedSynergyVectorFlat = getBuffer(data, "fixedSynergyVectorFlat", true);
    p.bilateralNumWeights = getCount(data, "bilateralNumWeights");
    p.bMatrix = getBuffer(data, "Bmatrix", true);
    const ncp::Buffer types = getBuffer(data, "costTermTypes", true);
    const ncp::Buffer errors = getBuffer(data, "costTermMaxAllowableErrors",
        true);
    const ncp::Buffer centers = getBuffer(data, "costTermErrorCenters", true);
    if (errors.size() != types.size() || centers.size() != types.size()) {
        throw std::invalid_argument("Cost term arrays must have the same "
            "length");
    }
    for (size_t i = 0; i < types.size(); ++i) {
        ncp::CostTerm term;
        term.type = (int)types[i];
        term.maxAllowableError = errors[i];
        term.errorCenter = centers[i];
        p.costTerms.push_back(term);
    }
    p.momentArms = getBuffer(data, "momentArms", true);
    p.maxIsometricForce = getBuffer(data, "maxIsometricForce", true);
    p.cosPennationAngle = getBuffer(data, "cosPennationAngle", true);
    p.activeForce = getBuffer(data, "activeForce", true);
    p.forceVelocity = getBuffer(data, "forceVelocity", true);
    p.passiveForce = getBuffer(data, "passiveForce", true);
    p.inverseDynamicsMoments = getBuffer(data, "inverseDynamicsMoments",
        true);
    p.hasMtpColumns = getScalar(data, "hasMtpColumns") != 0;
    p.mtpMask = getMask(data, "mtpMask");
    p.hasMtpActivations = getScalar(data, "hasMtpActivations") != 0;
    p.mtpActivations = getBuffer(data, "mtpActivations", true);
    p.activationGroups = getGroups(data, "activationGroups");
    p.fiberLengthGroups = getGroups(data, "fiberLengthGroups");
    return p;
}

std::string getKey(const mxArray* data) {
    const mxArray* field = getField(data, "key");
    if (!mxIsChar(field)) {
        throw std::invalid_argument("data.key must be a char array");
    }
    char* text = mxArrayToUTF8String(field);
    std::string key(text);
    mxFree(text);
    return key;
}

// Returns 0 on success, 1 for a setup error and 2 for an evaluation error,
// with the reason in message.
int evaluate(int nrhs, const mxArray* prhs[], std::vector<double>& output,
        std::string& message) {
    try {
        if (!mxIsStruct(prhs[0])) {
            throw std::invalid_argument("data must be a struct");
        }
        const std::string key = getKey(prhs[0]);
        if (!evaluator || key != evaluatorKey) {
            evaluator.reset();
            evaluatorKey.clear();
            evaluator.reset(new ncp::Evaluator(parseProblem(prhs[0])));
            evaluatorKey = key;
        }
    } catch (const std::exception& error) {
        message = error.what();
        return 1;
    }
    try {
        if (!mxIsDouble(prhs[1]) || mxIsComplex(prhs[1]) ||
                mxIsSparse(prhs[1])) {
            throw std::invalid_argument("values must be real full doubles");
        }
        const double* values = mxGetDoubles(prhs[1]);
        const ncp::Index numValues = mxGetNumberOfElements(prhs[1]);
        if (nrhs == 2) {
            output.assign(1, evaluator->cost(values, numValues));
        } else {
            if (!mxIsDouble(prhs[2]) || mxIsComplex(prhs[2]) ||
                    mxIsSparse(prhs[2])) {
                throw std::invalid_argument(
                    "normalizationTarget must be real full doubles");
            }
            output.resize(evaluator->numConstraintRows());
            evaluator->magnitudeConstraint(values, numValues,
                mxGetDoubles(prhs[2]), mxGetNumberOfElements(prhs[2]),
                output.data());
        }
    } catch (const std::exception& error) {
        message = error.what();
        return 2;
    }
    return 0;
}

} // namespace

void mexFunction(int nlhs, mxArray* plhs[], int nrhs, const mxArray* prhs[])
{
    mexAtExit(clearMemory);
    if (nrhs == 0) {
        clearMemory();
        return;
    }
    if (nrhs != 2 && nrhs != 3) {
        mexErrMsgIdAndTxt("nmsm:ncpMex:input", "Expected 0, 2 or 3 inputs");
    }
    // The C++ objects are destroyed before an error is raised, because
    // mexErrMsgIdAndTxt does not run destructors.
    static char errorText[1024];
    int status;
    {
        std::vector<double> output;
        std::string message;
        status = evaluate(nrhs, prhs, output, message);
        if (status == 0) {
            plhs[0] = mxCreateDoubleMatrix(output.size(), 1, mxREAL);
            std::copy(output.begin(), output.end(), mxGetDoubles(plhs[0]));
            return;
        }
        snprintf(errorText, sizeof(errorText), "%s", message.c_str());
    }
    mexErrMsgIdAndTxt(status == 1 ? "nmsm:ncpMex:setup" :
        "nmsm:ncpMex:evaluation", "%s", errorText);
}
