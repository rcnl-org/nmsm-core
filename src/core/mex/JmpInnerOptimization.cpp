// This file is part of the NMSM Pipeline, see file for full license.
//
// MEX implementation of the Joint Model Personalization inner optimization
// (computeInnerOptimization.m). For one set of design variable values it
//   1. copies the cached base model,
//   2. applies every joint frame, body scaling and marker adjustment,
//   3. builds the MarkersReference and removes unused model markers,
//   4. tracks every marker frame with OpenSim's InverseKinematicsSolver,
// and returns the per-frame, per-marker errors in the same order and with
// the same scaling as computeInverseKinematicsSquaredError.m (before the
// division by the desired error, which stays in MATLAB).
//
// Usage:
//   errors = jmpInnerOptimizationMex(modelFile, markerFile, markerNames, ...
//       types, names, coordinates, values, anatomicalMarkers, accuracy, ...
//       timing)
//   types:       1 parent translation, 2 parent orientation,
//                3 child translation,  4 child orientation,
//                5 body scaling,       6 marker position
//   names:       cell array of joint, body or marker names
//   coordinates: 0-based coordinate (joint) or axis (marker) index
//   values:      already rounded design variable values
//   accuracy:    IK accuracy, NaN for the solver default
//   timing:      [startTime numFrames frequency finishTime], NaN entries
//                use the MarkersReference values
// An error with identifier "nmsm:jmpMex:trackingFailed" means the IK
// tracking itself failed (the MATLAB caller substitutes a large error then);
// any other error is a setup problem and is passed on.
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
#include <OpenSim/OpenSim.h>
#include <cmath>
#include <filesystem>
#include <memory>
#include <stdexcept>
#include <sstream>
#include <string>
#include <vector>

using namespace OpenSim;
using namespace SimTK;

namespace {

// The base model is loaded once per model file (path and modification
// time) and copied for every evaluation, like the persistent model in
// computeInnerOptimization.m.
std::unique_ptr<Model> baseModel;
std::string baseModelKey;

void clearMemory() {
    baseModel.reset();
    baseModelKey.clear();
}

std::string fileKey(const std::string& path) {
    std::error_code code;
    auto time = std::filesystem::last_write_time(path, code);
    auto size = std::filesystem::file_size(path, code);
    std::ostringstream key;
    key << path << "|" << time.time_since_epoch().count() << "|" << size;
    return key.str();
}

std::string getString(const mxArray* array, const char* what) {
    if (!mxIsChar(array)) {
        mexErrMsgIdAndTxt("nmsm:jmpMex:input", "%s must be a char array",
            what);
    }
    char* text = mxArrayToUTF8String(array);
    std::string output(text);
    mxFree(text);
    return output;
}

std::vector<std::string> getStrings(const mxArray* array, const char* what) {
    if (!mxIsCell(array)) {
        mexErrMsgIdAndTxt("nmsm:jmpMex:input", "%s must be a cell array",
            what);
    }
    std::vector<std::string> output;
    for (mwIndex i = 0; i < mxGetNumberOfElements(array); ++i) {
        output.push_back(getString(mxGetCell(array, i), what));
    }
    return output;
}

std::vector<double> getDoubles(const mxArray* array, const char* what) {
    if (!mxIsDouble(array) && !mxIsLogical(array)) {
        mexErrMsgIdAndTxt("nmsm:jmpMex:input", "%s must be numeric", what);
    }
    std::vector<double> output(mxGetNumberOfElements(array));
    if (mxIsLogical(array)) {
        const mxLogical* data = mxGetLogicals(array);
        for (size_t i = 0; i < output.size(); ++i) output[i] = data[i];
    } else {
        const double* data = mxGetPr(array);
        for (size_t i = 0; i < output.size(); ++i) output[i] = data[i];
    }
    return output;
}

// adjustParent/ChildTranslation/Orientation.m
void adjustJointFrame(Model& model, const std::string& jointName,
        bool isParent, bool isTranslation, int coordinate, double value) {
    Joint& joint = model.updJointSet().get(jointName);
    const PhysicalFrame& frame = isParent ? joint.getParentFrame() :
        joint.getChildFrame();
    PhysicalOffsetFrame* offsetFrame = const_cast<PhysicalOffsetFrame*>(
        dynamic_cast<const PhysicalOffsetFrame*>(&frame));
    if (offsetFrame == nullptr) {
        throw std::runtime_error("Joint " + jointName + " frame is not an offset "
            "frame");
    }
    if (isTranslation) {
        Vec3 translation = offsetFrame->get_translation();
        translation[coordinate] = value;
        offsetFrame->set_translation(translation);
    } else {
        Vec3 orientation = offsetFrame->get_orientation();
        orientation[coordinate] = value;
        offsetFrame->set_orientation(orientation);
    }
}

// The last "/"-separated part of a property's text (adjustBodyScaling.m).
std::string lastPathPart(const std::string& text) {
    size_t position = text.find_last_of('/');
    return position == std::string::npos ? text : text.substr(position + 1);
}

// adjustBodyScaling.m
void adjustBodyScaling(Model& model, const std::string& bodyName,
        double value, bool anatomicalMarkers) {
    std::vector<std::string> markers;
    std::vector<Vec3> markerLocations;
    if (!anatomicalMarkers) {
        // getMarkersFromBody.m
        const MarkerSet& markerSet = model.getMarkerSet();
        for (int i = 0; i < markerSet.getSize(); ++i) {
            const Marker& marker = markerSet.get(i);
            const Component* parent = model.findComponent(
                marker.getSocket("parent_frame").getConnecteePath());
            if (parent != nullptr && parent->getName() == bodyName &&
                    std::find(markers.begin(), markers.end(),
                        marker.getName()) == markers.end()) {
                markers.push_back(marker.getName());
            }
        }
        for (const std::string& name : markers) {
            markerLocations.push_back(
                model.getMarkerSet().get(name).get_location());
        }
    }

    SimTK::State& state = model.initializeState();

    // getScalingParameterValue.m
    double currentScale = model.getBodySet().get(bodyName)
        .get_attached_geometry(0).get_scale_factors()[0];
    double scaleFactor = value / currentScale;
    ScaleSet scaleSet;
    Scale scale;
    scale.setSegmentName(bodyName);
    scale.setScaleFactors(Vec3(scaleFactor));
    scale.setApply(true);
    scaleSet.cloneAndAppend(scale);
    model.scale(state, scaleSet, true, -1.0);

    // The MATLAB version wraps the whole loop in one try/catch, so the
    // first failure stops the remaining constraints from being scaled.
    try {
        ConstraintSet& constraints = model.updConstraintSet();
        for (int i = 0; i < constraints.getSize(); ++i) {
            OpenSim::Constraint& constraint = constraints.get(i);
            std::string parent = lastPathPart(constraint.getPropertyByName(
                "socket_body_1").toString());
            std::string child = lastPathPart(constraint.getPropertyByName(
                "socket_body_2").toString());
            PointConstraint* point =
                dynamic_cast<PointConstraint*>(&constraint);
            if (parent == bodyName) {
                if (point == nullptr) throw std::runtime_error("not a PointConstraint");
                point->set_location_body_1(
                    point->get_location_body_1() * scaleFactor);
            } else if (child == bodyName) {
                if (point == nullptr) throw std::runtime_error("not a PointConstraint");
                point->set_location_body_2(
                    point->get_location_body_2() * scaleFactor);
            }
        }
    } catch (...) {}

    if (!anatomicalMarkers) {
        for (size_t i = 0; i < markers.size(); ++i) {
            model.updMarkerSet().get(markers[i]).set_location(
                markerLocations[i]);
        }
    }
}

// adjustMarkerPosition.m
void adjustMarkerPosition(Model& model, const std::string& markerName,
        int axis, double value) {
    Marker& marker = model.updMarkerSet().get(markerName);
    Vec3 location = marker.get_location();
    location[axis] = value;
    marker.set_location(location);
}

// removeNonUsedMarkers.m
void removeNonUsedMarkers(Model& model,
        const std::vector<std::string>& keptMarkerNames) {
    std::vector<int> toBeRemoved;
    for (int i = 0; i < model.getMarkerSet().getSize(); ++i) {
        const std::string& name = model.getMarkerSet().get(i).getName();
        if (std::find(keptMarkerNames.begin(), keptMarkerNames.end(), name)
                == keptMarkerNames.end()) {
            toBeRemoved.push_back(i);
        }
    }
    MarkerSet& markerSet = model.updMarkerSet();
    for (auto it = toBeRemoved.rbegin(); it != toBeRemoved.rend(); ++it) {
        markerSet.remove(*it);
    }
}

// Silences std::cout (initSystem prints) for the lifetime of the object.
class CoutSilencer {
public:
    CoutSilencer() : old(std::cout.rdbuf(buffer.rdbuf())) {}
    ~CoutSilencer() { std::cout.rdbuf(old); }
private:
    std::ostringstream buffer;
    std::streambuf* old;
};

// Runs one evaluation. Returns 0 on success, 1 for a setup error and 2 for
// an IK tracking error, with the reason in message. All OpenSim objects are
// released before returning, so the caller can raise a MATLAB error safely
// (mexErrMsgIdAndTxt does not run C++ destructors).
int evaluate(const std::string& modelFile, const std::string& markerFile,
        const std::vector<std::string>& markerNames,
        const std::vector<double>& types,
        const std::vector<std::string>& names,
        const std::vector<double>& coordinates,
        const std::vector<double>& values,
        const std::vector<double>& anatomical, double accuracy,
        const std::vector<double>& timing, std::vector<double>& errors,
        std::string& message) {
    CoutSilencer silencer;
    std::unique_ptr<Model> model;
    std::unique_ptr<InverseKinematicsSolver> ikSolver;
    std::unique_ptr<MarkersReference> markersReference;
    try {
        const std::string key = fileKey(modelFile);
        if (!baseModel || key != baseModelKey) {
            baseModel.reset(new Model(modelFile));
            baseModelKey = key;
        }
        // The pipeline's Model.m copies the model and calls initSystem().
        model.reset(new Model(*baseModel));
        model->initSystem();
        for (size_t i = 0; i < types.size(); ++i) {
            const int type = static_cast<int>(types[i]);
            const int coordinate = static_cast<int>(coordinates[i]);
            switch (type) {
                case 1: case 2: case 3: case 4:
                    adjustJointFrame(*model, names[i], type <= 2,
                        type == 1 || type == 3, coordinate, values[i]);
                    break;
                case 5:
                    adjustBodyScaling(*model, names[i], values[i],
                        anatomical[i] != 0);
                    break;
                case 6:
                    adjustMarkerPosition(*model, names[i], coordinate,
                        values[i]);
                    break;
                default:
                    throw std::runtime_error("Unknown adjustment type");
            }
        }

        // makeJmpMarkerRef.m
        Set<MarkerWeight> markerWeights;
        for (const std::string& name : markerNames) {
            markerWeights.cloneAndAppend(MarkerWeight(name, 1.0));
        }
        markersReference.reset(new MarkersReference(markerFile,
            markerWeights));
        markersReference->setMarkerWeightSet(markerWeights);
        removeNonUsedMarkers(*model, markerNames);

        // computeInnerOptimizationHeuristic.m
        SimTK::Array_<CoordinateReference> coordinateReferences;
        ikSolver.reset(new InverseKinematicsSolver(*model,
            *markersReference, coordinateReferences));
        if (!std::isnan(accuracy)) ikSolver->setAccuracy(accuracy);
    } catch (const std::exception& error) {
        message = error.what();
        return 1;
    }

    // computeInverseKinematicsSquaredError.m
    try {
        SimTK::State& state = model->initSystem();
        const SimTK::Vec2 validTimeRange =
            markersReference->getValidTimeRange();
        state.setTime(std::isnan(timing[0]) ? validTimeRange[0] :
            timing[0]);
        ikSolver->assemble(state);
        const double numFrames = std::isnan(timing[1]) ?
            static_cast<double>(markersReference->getNumFrames()) :
            timing[1];
        const double frequency = std::isnan(timing[2]) ?
            markersReference->getSamplingFrequency() : timing[2];
        const double finishTime = std::isnan(timing[3]) ?
            validTimeRange[1] : timing[3];
        const TimeSeriesTable_<Vec3>& markerTable =
            markersReference->getMarkerTable();
        const std::vector<double>& times = markerTable.getIndependentColumn();

        const int numMarkers = ikSolver->getNumMarkersInUse();
        SimTK::Array_<double> markerErrors(numMarkers, 0.0);
        int frameCounter = 0;
        for (int i = 1; i <= numFrames; ++i) {
            ikSolver->track(state);
            ikSolver->computeCurrentMarkerErrors(markerErrors);
            // calculateFrameSquaredError.m
            const double scale = std::sqrt(static_cast<double>(numMarkers));
            for (int j = 0; j < numMarkers; ++j) {
                errors.push_back(markerErrors[j] / scale);
            }
            ++frameCounter;
            if (state.getTime() + 1 / frequency > finishTime) break;
            const double time = times[markerTable.getNearestRowIndexForTime(
                state.getTime() + 1 / frequency - 0.00001)];
            state.setTime(time);
        }
        const double frameScale = std::sqrt(static_cast<double>(
            frameCounter));
        for (double& error : errors) error /= frameScale;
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
    if (nrhs != 10) {
        mexErrMsgIdAndTxt("nmsm:jmpMex:input", "Expected 10 inputs");
    }
    std::vector<double> errors;
    std::string message;
    int status;
    {
        const std::string modelFile = getString(prhs[0], "modelFile");
        const std::string markerFile = getString(prhs[1], "markerFile");
        const std::vector<std::string> markerNames =
            getStrings(prhs[2], "markerNames");
        const std::vector<double> types = getDoubles(prhs[3], "types");
        const std::vector<std::string> names = getStrings(prhs[4], "names");
        const std::vector<double> coordinates =
            getDoubles(prhs[5], "coordinates");
        const std::vector<double> values = getDoubles(prhs[6], "values");
        const std::vector<double> anatomical =
            getDoubles(prhs[7], "anatomicalMarkers");
        const double accuracy = mxGetScalar(prhs[8]);
        const std::vector<double> timing = getDoubles(prhs[9], "timing");
        if (names.size() != types.size()
                || coordinates.size() != types.size()
                || values.size() != types.size()
                || anatomical.size() != types.size() || timing.size() != 4) {
            message = "Adjustment inputs must have the same length and "
                "timing must have 4 values";
            status = 1;
        } else {
            status = evaluate(modelFile, markerFile, markerNames, types,
                names, coordinates, values, anatomical, accuracy, timing,
                errors, message);
        }
    }
    if (status == 1) {
        mexErrMsgIdAndTxt("nmsm:jmpMex:setup", "%s", message.c_str());
    } else if (status == 2) {
        mexErrMsgIdAndTxt("nmsm:jmpMex:trackingFailed", "%s",
            message.c_str());
    }

    plhs[0] = mxCreateDoubleMatrix(1, errors.size(), mxREAL);
    std::copy(errors.begin(), errors.end(), mxGetPr(plhs[0]));
}
