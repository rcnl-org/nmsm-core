// This file is part of the NMSM Pipeline, see file for full license.
//
// MEX wrapper of the Ground Contact Personalization task cost (GcpCost.h),
// the compiled version of calcGroundContactPersonalizationTaskCost.m.
//
// Usage:
//   cost = gcpModeledValuesMex(values, problem)
//   gcpModeledValuesMex()          % releases the cached problem and models
//   values:  design variables, as lsqnonlin passes them
//   problem: struct made once per task by
//            prepareGroundContactPersonalizationMexProblem.m
//   cost:    the same row vector as calcGroundContactPersonalizationTaskCost
//
// The parsed problem is cached by problem.id (a new id for every task) and
// maxNumCompThreads, and each foot model by its file (path, modification
// time and size), so a parallel worker loads them once per task.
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
#include "GcpCost.h"
#include <filesystem>
#include <map>
#include <sstream>

namespace {

std::unique_ptr<gcp::GcpProblem> cachedProblem;
std::string cachedProblemId;
std::map<std::string, std::unique_ptr<gcp::FootKinematics>> cachedModels;

void clearMemory() {
    cachedProblem.reset();
    cachedProblemId.clear();
    cachedModels.clear();
}

std::string fileKey(const std::string& path) {
    std::error_code code;
    auto time = std::filesystem::last_write_time(path, code);
    auto size = std::filesystem::file_size(path, code);
    std::ostringstream key;
    key << path << "|" << time.time_since_epoch().count() << "|" << size;
    return key.str();
}

// Silences std::cout (model loading prints) for the lifetime of the object
class CoutSilencer {
public:
    CoutSilencer() : old(std::cout.rdbuf(buffer.rdbuf())) {}
    ~CoutSilencer() { std::cout.rdbuf(old); }
private:
    std::ostringstream buffer;
    std::streambuf* old;
};

// --- mxArray readers (throw std::runtime_error on bad input) -------------

const mxArray* field(const mxArray* structure, const char* name,
        mwIndex index = 0) {
    const mxArray* value = mxGetField(structure, index, name);
    if (value == nullptr) {
        throw std::runtime_error(std::string("Missing problem field ") +
            name);
    }
    return value;
}

std::vector<double> doubles(const mxArray* array, const char* name) {
    if (!mxIsDouble(array) && !mxIsLogical(array)) {
        throw std::runtime_error(std::string(name) + " must be numeric");
    }
    if (mxIsDouble(array) && mxIsComplex(array)) {
        throw std::runtime_error(std::string(name) + " must be real");
    }
    std::vector<double> output(mxGetNumberOfElements(array));
    if (mxIsLogical(array)) {
        const mxLogical* data = mxGetLogicals(array);
        for (size_t i = 0; i < output.size(); ++i) output[i] = data[i];
    } else {
        const double* data = mxGetPr(array);
        std::copy(data, data + output.size(), output.begin());
    }
    return output;
}

std::vector<double> doubles(const mxArray* structure, const char* name,
        mwIndex index, size_t expected) {
    std::vector<double> output = doubles(field(structure, name, index),
        name);
    if (expected != static_cast<size_t>(-1) && output.size() != expected) {
        throw std::runtime_error(std::string("Problem field ") + name +
            " has the wrong size");
    }
    return output;
}

double scalar(const mxArray* structure, const char* name, mwIndex index = 0)
{
    return doubles(structure, name, index, 1)[0];
}

std::string text(const mxArray* array, const char* name) {
    if (!mxIsChar(array)) {
        throw std::runtime_error(std::string(name) + " must be a char "
            "array");
    }
    char* value = mxArrayToUTF8String(array);
    std::string output(value);
    mxFree(value);
    return output;
}

std::vector<std::string> texts(const mxArray* array, const char* name) {
    if (!mxIsCell(array)) {
        throw std::runtime_error(std::string(name) + " must be a cell "
            "array");
    }
    std::vector<std::string> output;
    for (mwIndex i = 0; i < mxGetNumberOfElements(array); ++i) {
        output.push_back(text(mxGetCell(array, i), name));
    }
    return output;
}

gcp::PointSet pointSet(const mxArray* surfaces, mwIndex index,
        const char* locationsName, const char* bodiesName) {
    gcp::PointSet set;
    std::vector<double> bodies = doubles(surfaces, bodiesName, index, -1);
    set.locations = doubles(surfaces, locationsName, index,
        3 * bodies.size());
    for (double body : bodies) set.bodies.push_back(static_cast<int>(body));
    return set;
}

std::unique_ptr<gcp::GcpProblem> parseProblem(const mxArray* input) {
    if (!mxIsStruct(input)) {
        throw std::runtime_error("problem must be a struct");
    }
    std::unique_ptr<gcp::GcpProblem> problem(new gcp::GcpProblem);
    const std::vector<double> designVariables = doubles(input,
        "designVariables", 0, 10);
    for (int i = 0; i < 10; ++i) {
        problem->designVariables[i] = designVariables[i] != 0;
    }
    problem->springConstants = doubles(input, "springConstants", 0, -1);
    problem->dampingFactor = scalar(input, "dampingFactor");
    problem->dynamicFrictionCoefficient = scalar(input,
        "dynamicFrictionCoefficient");
    problem->viscousFrictionCoefficient = scalar(input,
        "viscousFrictionCoefficient");
    problem->restingSpringLength = scalar(input, "restingSpringLength");
    problem->latchingVelocity = scalar(input, "latchingVelocity");
    problem->neighborStandardDeviation = scalar(input,
        "neighborStandardDeviation");

    const std::vector<double> types = doubles(input, "costTypes", 0, -1);
    const std::vector<double> maxErrors = doubles(input,
        "costMaxAllowableErrors", 0, types.size());
    const std::vector<double> axes = doubles(input, "costAxes", 0,
        3 * types.size());
    for (size_t i = 0; i < types.size(); ++i) {
        gcp::CostTerm term;
        term.type = static_cast<int>(types[i]);
        if (term.type < gcp::MarkerPosition ||
                term.type > gcp::ForcePlateRotationRegularization) {
            throw std::runtime_error("Unknown cost term type");
        }
        term.maxAllowableError = maxErrors[i];
        for (int axis = 0; axis < 3; ++axis) {
            term.axes[axis] = axes[3 * i + axis] != 0;
        }
        problem->costTerms.push_back(term);
    }

    const mxArray* surfaces = field(input, "surfaces");
    if (!mxIsStruct(surfaces)) {
        throw std::runtime_error("surfaces must be a struct array");
    }
    const size_t numSurfaces = mxGetNumberOfElements(surfaces);
    problem->surfaces.resize(numSurfaces);
    for (mwIndex s = 0; s < numSurfaces; ++s) {
        gcp::Surface& surface = problem->surfaces[s];
        surface.modelFile = text(field(surfaces, "modelFile", s),
            "modelFile");
        surface.coordinateLabels = texts(field(surfaces, "coordinateLabels",
            s), "coordinateLabels");
        surface.footMarkers = pointSet(surfaces, s, "footMarkerLocations",
            "footMarkerBodies");
        surface.springMarkers = pointSet(surfaces, s,
            "springMarkerLocations", "springMarkerBodies");
        surface.midfootIndex = static_cast<int>(scalar(surfaces,
            "midfootIndex", s)) - 1;
        surface.time = doubles(surfaces, "time", s, -1);
        const size_t T = surface.time.size();
        surface.numFrames = static_cast<std::ptrdiff_t>(T);
        const mxArray* positionMatrix = field(surfaces, "positionMatrix", s);
        surface.numNodes = static_cast<std::ptrdiff_t>(
            mxGetN(positionMatrix));
        const size_t numNodes = surface.numNodes;
        surface.positionMatrix = doubles(surfaces, "positionMatrix", s,
            T * numNodes);
        surface.velocityMatrix = doubles(surfaces, "velocityMatrix", s,
            T * numNodes);
        surface.bSplineCoefficients = doubles(surfaces,
            "bSplineCoefficients", s, numNodes * 7);
        surface.experimentalJointPositions = doubles(surfaces,
            "experimentalJointPositions", s, 7 * T);
        surface.experimentalForces = doubles(surfaces, "experimentalForces",
            s, 3 * T);
        surface.experimentalMoments = doubles(surfaces,
            "experimentalMoments", s, 3 * T);
        surface.forcesSlope = doubles(surfaces, "forcesSlope", s, 3 * T);
        surface.momentsSlope = doubles(surfaces, "momentsSlope", s, 3 * T);
        const size_t numMarkers = surface.footMarkers.size();
        surface.markerPositions = doubles(surfaces, "markerPositions", s,
            3 * T * numMarkers);
        surface.markerVelocities = doubles(surfaces, "markerVelocities", s,
            3 * T * numMarkers);
        const std::vector<double> shift = doubles(surfaces,
            "electricalCenterShift", s, 3);
        std::copy(shift.begin(), shift.end(), surface.electricalCenterShift);
        surface.forcePlateRotation = scalar(surfaces, "forcePlateRotation",
            s);
        surface.rotationMatrix = doubles(surfaces, "rotationMatrix", s, 9);
        surface.beltSpeed = scalar(surfaces, "beltSpeed", s);
        const mxArray* slopePosition = field(surfaces, "slopePositionMatrix",
            s);
        const size_t slopeNodes = mxGetN(slopePosition);
        surface.slope.initialize(
            doubles(surfaces, "slopePositionMatrix", s, T * slopeNodes),
            doubles(surfaces, "slopeVelocityMatrix", s, T * slopeNodes),
            static_cast<std::ptrdiff_t>(T),
            static_cast<std::ptrdiff_t>(slopeNodes));
        if (surface.midfootIndex >= static_cast<int>(numMarkers) ||
                (surface.midfootIndex < 0 && gcp::detail::hasType(*problem,
                {gcp::GroundReactionMoment,
                gcp::GroundReactionMomentSlope}))) {
            throw std::runtime_error("Invalid midfoot superior marker index");
        }
        if (T < 1) throw std::runtime_error("No time points");
    }
    gcp::prepareGcpProblem(*problem);
    return problem;
}

// Runs one evaluation. Returns 0 on success, or 1 with the reason in
// message. Every C++ object is released before returning, so the caller
// can raise a MATLAB error safely.
int evaluate(const mxArray* valuesArray, const mxArray* problemArray,
        int threads, std::vector<double>& cost, std::string& message) {
    CoutSilencer silencer;
    try {
        if (!mxIsDouble(valuesArray) || mxIsComplex(valuesArray)) {
            throw std::runtime_error("values must be real double");
        }
        // The per-task values depend on the computational thread count
        // (see gcp::LeastSquares), so they are computed again if it changes
        const std::string id = text(field(problemArray, "id"), "id") + "|" +
            std::to_string(threads);
        if (!cachedProblem || id != cachedProblemId) {
            cachedProblem.reset();
            cachedProblem = parseProblem(problemArray);
            cachedProblemId = id;
        }
        std::vector<gcp::FootKinematics*> kinematics;
        for (const gcp::Surface& surface : cachedProblem->surfaces) {
            std::string key = fileKey(surface.modelFile);
            for (const std::string& label : surface.coordinateLabels) {
                key += "|" + label;
            }
            auto found = cachedModels.find(key);
            if (found == cachedModels.end()) {
                // A rewritten file replaces the model loaded from it
                for (auto it = cachedModels.begin();
                        it != cachedModels.end();) {
                    if (it->first.rfind(surface.modelFile + "|", 0) == 0) {
                        it = cachedModels.erase(it);
                    } else {
                        ++it;
                    }
                }
                found = cachedModels.emplace(key,
                    std::unique_ptr<gcp::FootKinematics>(
                    new gcp::FootKinematics(surface.modelFile,
                    surface.coordinateLabels))).first;
            }
            kinematics.push_back(found->second.get());
        }
        cost = gcp::evaluateGcpCost(*cachedProblem, mxGetPr(valuesArray),
            mxGetNumberOfElements(valuesArray), kinematics);
    } catch (const std::exception& error) {
        message = error.what();
        cachedProblem.reset();
        cachedProblemId.clear();
        return 1;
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
    if (nrhs != 2) {
        mexErrMsgIdAndTxt("nmsm:gcpMex:input", "Expected 2 inputs");
    }
    // mexErrMsgIdAndTxt does not run destructors, so the error is raised
    // after the C++ objects are gone
    static char errorText[1024];
    bool failed = false;
    int threads = 0;
    mxArray* threadCount = nullptr;
    mxArray* exception = mexCallMATLABWithTrap(1, &threadCount, 0, nullptr,
        "maxNumCompThreads");
    if (exception != nullptr) {
        mxDestroyArray(exception);
    } else if (threadCount != nullptr) {
        threads = static_cast<int>(mxGetScalar(threadCount));
        mxDestroyArray(threadCount);
    }
    {
        std::vector<double> cost;
        std::string message;
        if (evaluate(prhs[0], prhs[1], threads, cost, message) != 0) {
            failed = true;
            snprintf(errorText, sizeof(errorText), "%s", message.c_str());
        } else {
            plhs[0] = mxCreateDoubleMatrix(1, cost.size(), mxREAL);
            std::copy(cost.begin(), cost.end(), mxGetPr(plhs[0]));
        }
    }
    if (failed) {
        mexErrMsgIdAndTxt("nmsm:gcpMex:evaluation", "%s", errorText);
    }
}
