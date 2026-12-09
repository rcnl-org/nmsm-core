// This file is part of the NMSM Pipeline, see file for full license.
//
// MEX implementation of the Joint Model Personalization inner optimization
// (computeInnerOptimization.m) with a dedicated inverse kinematics solver.
//
// Profiling showed that ~90-95% of every JMP cost evaluation is spent in
// OpenSim's InverseKinematicsSolver::track(), 15-20 ms per frame whatever
// the number of markers or coordinates. track() hands every frame to
// SimTK::Optimizer (IPOPT when the model has constraints, LBFGS otherwise),
// which does not use the least-squares structure of the problem. This file
// solves the same problem,
//     min_q  sum_i w_i |p_i(q) - x_i|^2
//     s.t.   holonomic constraints (e.g. coordinate couplers) = 0
//            clamped coordinates within their ranges
//            locked coordinates fixed
// with a damped Gauss-Newton (Levenberg-Marquardt) method that uses
// Simbody's analytic station and constraint Jacobians and converges in a
// few iterations from the previous frame's solution.
//
// For one set of design variable values it
//   1. copies the cached base model (forces removed, they do not affect
//      kinematics),
//   2. applies every joint frame, body scaling and marker adjustment
//      (same code as JmpInnerOptimization.cpp),
//   3. removes unused model markers and uses the cached MarkersReference,
//   4. solves IK at every marker frame, frame-to-frame warm started,
// and returns the per-frame, per-marker errors in the same order and with
// the same scaling as computeInverseKinematicsSquaredError.m (before the
// division by the desired error, which stays in MATLAB).
//
// The first frame starts from the previous evaluation's first-frame
// solution of the same task. The first evaluation of a task (or any
// evaluation whose warm start fails) assembles the first frame with
// OpenSim's InverseKinematicsSolver::assemble(), as the MATLAB code does,
// before refining it.
//
// Usage: same inputs as jmpInnerOptimizationMex,
//   errors = jmpFastIkMex(modelFile, markerFile, markerNames, types, ...
//       names, coordinates, values, anatomicalMarkers, accuracy, timing)
// accuracy is accepted for compatibility; the solver converges to
// machine-level tolerance on the step.
// An error with identifier "nmsm:jmpMex:trackingFailed" means the IK
// itself failed (the MATLAB caller substitutes a large error then); any
// other error is a setup problem and is passed on.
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
#include <algorithm>
#include <cmath>
#include <filesystem>
#include <map>
#include <memory>
#include <stdexcept>
#include <sstream>
#include <string>
#include <vector>
#include <chrono>

using namespace OpenSim;
using namespace SimTK;

namespace {

// ---------------------------------------------------------------------
// Persistent data (per MATLAB process)
// ---------------------------------------------------------------------

// Base model, loaded once per model file (path, modification time, size),
// with its forces removed.
std::unique_ptr<Model> baseModel;
std::string baseModelKey;

// MarkersReference, read once per marker file and marker name list.
std::unique_ptr<MarkersReference> markersReference;
std::string markersReferenceKey;

// First-frame IK solution per task (model key + marker key + start time).
std::map<std::string, Vector> firstFrameSolutions;

// Solver statistics of the last evaluation (optional second output).
struct Statistics {
    double iterations = 0, rejectedSteps = 0, frames = 0;
    double coldStart = 0, setupSeconds = 0, ikSeconds = 0;
    double linearizeSeconds = 0, stepSeconds = 0, evaluateSeconds = 0;
} statistics;

double secondsSince(std::chrono::steady_clock::time_point start) {
    return std::chrono::duration<double>(
        std::chrono::steady_clock::now() - start).count();
}

void clearMemory() {
    baseModel.reset();
    baseModelKey.clear();
    markersReference.reset();
    markersReferenceKey.clear();
    firstFrameSolutions.clear();
}

std::string fileKey(const std::string& path) {
    std::error_code code;
    auto time = std::filesystem::last_write_time(path, code);
    auto size = std::filesystem::file_size(path, code);
    std::ostringstream key;
    key << path << "|" << time.time_since_epoch().count() << "|" << size;
    return key.str();
}

// ---------------------------------------------------------------------
// MATLAB input conversion
// ---------------------------------------------------------------------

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

// ---------------------------------------------------------------------
// Model adjustments (same as JmpInnerOptimization.cpp)
// ---------------------------------------------------------------------

// adjustParent/ChildTranslation/Orientation.m
void adjustJointFrame(Model& model, const std::string& jointName,
        bool isParent, bool isTranslation, int coordinate, double value) {
    Joint& joint = model.updJointSet().get(jointName);
    const PhysicalFrame& frame = isParent ? joint.getParentFrame() :
        joint.getChildFrame();
    PhysicalOffsetFrame* offsetFrame = const_cast<PhysicalOffsetFrame*>(
        dynamic_cast<const PhysicalOffsetFrame*>(&frame));
    if (offsetFrame == nullptr) {
        throw std::runtime_error("Joint " + jointName + " frame is not an "
            "offset frame");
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
                if (point == nullptr) {
                    throw std::runtime_error("not a PointConstraint");
                }
                point->set_location_body_1(
                    point->get_location_body_1() * scaleFactor);
            } else if (child == bodyName) {
                if (point == nullptr) {
                    throw std::runtime_error("not a PointConstraint");
                }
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

// ---------------------------------------------------------------------
// Gauss-Newton inverse kinematics
// ---------------------------------------------------------------------

// The IK problem for one model: tracked markers (in the order OpenSim's
// InverseKinematicsSolver uses), free generalized coordinates and bounds.
class GaussNewtonIk {
public:
    GaussNewtonIk(const Model& model, SimTK::State& state,
            const MarkersReference& reference)
        : model(model), matter(model.getMatterSubsystem()) {
        // Tracked markers: reference names (weighted markers only) that
        // exist in the model, in reference order (setupMarkersGoal).
        const SimTK::Array_<std::string>& names = reference.getNames();
        SimTK::Array_<double> weights;
        reference.getWeights(state, weights);
        const MarkerSet& markerSet = model.getMarkerSet();
        for (unsigned i = 0; i < names.size(); ++i) {
            const int index = markerSet.getIndex(names[i]);
            if (index < 0) continue;
            const Marker& marker = markerSet.get(index);
            referenceIndex.push_back(i);
            markerNames.push_back(names[i]);
            bodies.push_back(marker.getParentFrame().getMobilizedBodyIndex());
            stations.push_back(
                marker.getParentFrame().findTransformInBaseFrame() *
                marker.get_location());
            markerWeights.push_back(weights[i]);
        }

        // Locked coordinates are removed from the problem and their locks
        // released so they do not show up as constraints (AssemblySolver).
        // Prescribed mobilizers are fixed as well (SimTK::Assembler).
        const int nq = state.getNQ();
        isFree.assign(nq, true);
        lower.assign(nq, -Infinity);
        upper.assign(nq, Infinity);
        const CoordinateSet& coordinates = model.getCoordinateSet();
        for (int i = 0; i < coordinates.getSize(); ++i) {
            const Coordinate& coordinate = coordinates.get(i);
            const MobilizedBody& body =
                matter.getMobilizedBody(coordinate.getBodyIndex());
            const int q = body.getFirstQIndex(state) +
                coordinate.getMobilizerQIndex();
            if (coordinate.getLocked(state)) {
                isFree[q] = false;
                coordinate.setLocked(state, false);
            } else if (coordinate.getClamped(state)) {
                lower[q] = coordinate.getRangeMin();
                upper[q] = coordinate.getRangeMax();
            }
        }
        // Releasing a lock invalidates Stage::Instance
        model.getMultibodySystem().realize(state, Stage::Time);
        for (MobilizedBodyIndex b(0); b < matter.getNumBodies(); ++b) {
            const MobilizedBody& body = matter.getMobilizedBody(b);
            if (body.getQMotionMethod(state) != Motion::Free) {
                for (int k = 0; k < body.getNumQ(state); ++k) {
                    isFree[body.getFirstQIndex(state) + k] = false;
                }
            }
        }
        for (int q = 0; q < nq; ++q) if (isFree[q]) freeQ.push_back(q);
        findObservedQ(state);
    }

    int getNumMarkers() const { return (int) markerNames.size(); }
    const std::string& getMarkerName(int i) const { return markerNames[i]; }

    // Observed marker locations, in tracked-marker order, at a time.
    void setObservations(const MarkersReference& reference, double time) {
        SimTK::Array_<Vec3> values;
        reference.getValuesAtTime(time, values);
        observations.resize(referenceIndex.size());
        for (size_t i = 0; i < referenceIndex.size(); ++i) {
            observations[i] = values[referenceIndex[i]];
        }
    }

    // Per-marker distance between model and observation at the state's q,
    // zero for markers without an observation (NaN), like
    // SimTK::Markers::findCurrentMarkerError.
    void markerErrors(const SimTK::State& state,
            std::vector<double>& errors) const {
        model.getMultibodySystem().realize(state, Stage::Position);
        errors.resize(bodies.size());
        for (size_t i = 0; i < bodies.size(); ++i) {
            if (!observations[i].isFinite()) { errors[i] = 0; continue; }
            const Vec3 location = matter.getMobilizedBody(bodies[i])
                .findStationLocationInGround(state, stations[i]);
            errors[i] = (location - observations[i]).norm();
        }
    }

    // Solves the IK problem at the current observations, starting from the
    // state's q. Throws on failure.
    //
    // Only free q that can move a tracked marker (mobilizers between ground
    // and a marker's body) or that appear in a constraint are solved for;
    // the rest cannot change the marker error and keep their values, as
    // they do (up to optimizer noise) in OpenSim's solver.
    //
    // Convergence: a full step below stepTolerance, or an accepted step
    // below finalStepTolerance (Gauss-Newton's next step would be much
    // smaller), or a rejected step that small (round-off floor), each with
    // the constraints satisfied.
    static constexpr double stepTolerance = 1e-10;
    static constexpr double finalStepTolerance = 1e-7;
    static constexpr double constraintTolerance = 1e-10;
    // Or: an accepted step below costStepTolerance that lowered the cost by
    // at most costTolerance (relative). Later steps then only move q along
    // directions the markers do not observe (e.g. pelvis vs. hip rotation).
    static constexpr double costTolerance = 1e-10;
    static constexpr double costStepTolerance = 1e-4;
    // Damping floor (relative to the Gauss-Newton diagonal); keeps steps
    // out of directions no marker observes (e.g. pelvis vs. hip).
    static constexpr double lambdaMin = 1e-9;

    void solve(SimTK::State& state) const {
        Vector q = state.getQ();
        clampToBounds(q);
        state.updQ() = q;
        double cost, constraintError;
        evaluate(state, cost, constraintError);
        const std::vector<int> active = findActiveQ(state);
        const int na = (int) active.size();
        const int nr = 3 * (int) bodies.size();
        const int nc = state.getNQErr();
        std::vector<double> jacobian(nr * na), residual(nr),
            constraintJacobian(nc * na), constraintResidual(nc),
            step(na);
        double lambda = lambdaMin;
        const int maxIterations = 200;
        for (int iteration = 0; iteration < maxIterations; ++iteration) {
            ++statistics.iterations;
            auto t0 = std::chrono::steady_clock::now();
            linearize(state, active, jacobian, residual, constraintJacobian,
                constraintResidual);
            statistics.linearizeSeconds += secondsSince(t0);
            bool accepted = false;
            for (int attempt = 0; attempt < 30; ++attempt) {
                t0 = std::chrono::steady_clock::now();
                solveStep(state, active, jacobian, residual,
                    constraintJacobian, constraintResidual, lambda, step);
                statistics.stepSeconds += secondsSince(t0);
                double stepSize = 0;
                for (double s : step) stepSize = std::max(stepSize,
                    std::abs(s));
                if (lambda == lambdaMin && stepSize < stepTolerance &&
                        constraintError < constraintTolerance) {
                    return;
                }
                const Vector current = state.getQ();
                Vector trial = current;
                for (int k = 0; k < na; ++k) trial[active[k]] += step[k];
                clampToBounds(trial);
                state.updQ() = trial;
                double trialCost, trialConstraintError;
                t0 = std::chrono::steady_clock::now();
                evaluate(state, trialCost, trialConstraintError);
                statistics.evaluateSeconds += secondsSince(t0);
                if (merit(trialCost, trialConstraintError) <=
                        merit(cost, constraintError)) {
                    const double decrease = cost - trialCost;
                    cost = trialCost;
                    constraintError = trialConstraintError;
                    lambda = std::max(lambda / 10, lambdaMin);
                    accepted = true;
                    if (constraintError < constraintTolerance &&
                            (stepSize < finalStepTolerance ||
                             (stepSize < costStepTolerance &&
                              decrease <= costTolerance * cost + 1e-20))) {
                        return;
                    }
                    break;
                }
                state.updQ() = current; // reject the step
                ++statistics.rejectedSteps;
                if (stepSize < finalStepTolerance &&
                        constraintError < constraintTolerance) {
                    return; // round-off floor
                }
                lambda = std::max(lambda * 10, 1e-6);
            }
            if (!accepted) {
                if (constraintError < 1e-8) return; // cannot improve further
                throw std::runtime_error("Gauss-Newton IK failed to reduce "
                    "the marker error");
            }
        }
        if (constraintError > 1e-8) {
            throw std::runtime_error("Gauss-Newton IK did not satisfy the "
                "model constraints");
        }
    }

private:
    const Model& model;
    const SimbodyMatterSubsystem& matter;
    std::vector<unsigned> referenceIndex;
    std::vector<std::string> markerNames;
    SimTK::Array_<MobilizedBodyIndex> bodies;
    SimTK::Array_<Vec3> stations;
    std::vector<double> markerWeights;
    std::vector<Vec3> observations;
    std::vector<bool> isFree;
    std::vector<double> lower, upper;
    std::vector<int> freeQ;
    // Free q of the mobilizers between ground and any marker's body
    std::vector<bool> observedQ;

    static double merit(double cost, double constraintError) {
        return cost + 1e6 * constraintError * constraintError;
    }

    void clampToBounds(Vector& q) const {
        for (int k : freeQ) q[k] = std::min(std::max(q[k], lower[k]),
            upper[k]);
    }

    void findObservedQ(const SimTK::State& state) {
        observedQ.assign(state.getNQ(), false);
        for (MobilizedBodyIndex b : bodies) {
            while (b != GroundIndex) {
                const MobilizedBody& body = matter.getMobilizedBody(b);
                for (int k = 0; k < body.getNumQ(state); ++k) {
                    observedQ[body.getFirstQIndex(state) + k] = true;
                }
                b = body.getParentMobilizedBody().getMobilizedBodyIndex();
            }
        }
    }

    // Free q that are observed or appear in a constraint at this state.
    std::vector<int> findActiveQ(SimTK::State& state) const {
        std::vector<bool> inConstraint(state.getNQ(), false);
        if (state.getNQErr() > 0) {
            model.getMultibodySystem().realize(state, Stage::Position);
            Matrix pq;
            matter.calcPq(state, pq);
            for (int c = 0; c < pq.nrow(); ++c) {
                for (int k = 0; k < pq.ncol(); ++k) {
                    if (pq(c, k) != 0) inConstraint[k] = true;
                }
            }
        }
        std::vector<int> active;
        for (int k : freeQ) {
            if (observedQ[k] || inConstraint[k]) active.push_back(k);
        }
        return active;
    }

    // Weighted squared marker error and constraint error norm.
    void evaluate(SimTK::State& state, double& cost,
            double& constraintError) const {
        model.getMultibodySystem().realize(state, Stage::Position);
        cost = 0;
        for (size_t i = 0; i < bodies.size(); ++i) {
            if (!observations[i].isFinite()) continue;
            const Vec3 location = matter.getMobilizedBody(bodies[i])
                .findStationLocationInGround(state, stations[i]);
            cost += markerWeights[i] * (location - observations[i]).normSqr();
        }
        constraintError = state.getNQErr() > 0 ? state.getQErr().norm() : 0;
    }

    // Weighted residuals and Jacobians (row-major, w.r.t. the active q) at
    // the state.
    void linearize(SimTK::State& state, const std::vector<int>& active,
            std::vector<double>& jacobian, std::vector<double>& residual,
            std::vector<double>& constraintJacobian,
            std::vector<double>& constraintResidual) const {
        model.getMultibodySystem().realize(state, Stage::Position);
        const int nm = (int) bodies.size();
        const int nu = state.getNU();
        const int na = (int) active.size();

        Matrix stationJacobian; // 3nm x nu
        matter.calcStationJacobian(state, bodies, stations, stationJacobian);
        Vector row(nu), rowQ;
        for (int i = 0; i < nm; ++i) {
            const bool observed = observations[i].isFinite();
            const double scale = std::sqrt(markerWeights[i]);
            const Vec3 location = matter.getMobilizedBody(bodies[i])
                .findStationLocationInGround(state, stations[i]);
            for (int d = 0; d < 3; ++d) {
                const int r = 3 * i + d;
                double* jacobianRow = &jacobian[r * na];
                if (!observed) {
                    residual[r] = 0;
                    std::fill(jacobianRow, jacobianRow + na, 0.0);
                    continue;
                }
                residual[r] = scale * (location[d] - observations[i][d]);
                // dp/dq = dp/du * N^-1, computed row by row
                for (int k = 0; k < nu; ++k) row[k] = stationJacobian(r, k);
                matter.multiplyByNInv(state, true, row, rowQ);
                for (int k = 0; k < na; ++k) {
                    jacobianRow[k] = scale * rowQ[active[k]];
                }
            }
        }

        const int nc = state.getNQErr();
        if (nc > 0) {
            const Vector& qErr = state.getQErr();
            for (int c = 0; c < nc; ++c) constraintResidual[c] = qErr[c];
            // Row c of Pq = ~Pq * e_c (O(n) each, cheaper than calcPq)
            Vector unit(nc, 0.0), pqRow;
            for (int c = 0; c < nc; ++c) {
                unit[c] = 1;
                matter.multiplyByPqTranspose(state, unit, pqRow);
                unit[c] = 0;
                for (int k = 0; k < na; ++k) {
                    constraintJacobian[c * na + k] = pqRow[active[k]];
                }
            }
        }
    }

    // Solves the dense system a x = b (n x n, row-major) in place with
    // partial pivoting; b holds x on return.
    static void solveDense(std::vector<double>& a, std::vector<double>& b,
            int n) {
        for (int col = 0; col < n; ++col) {
            int pivot = col;
            for (int r = col + 1; r < n; ++r) {
                if (std::abs(a[r * n + col]) > std::abs(a[pivot * n + col])) {
                    pivot = r;
                }
            }
            if (a[pivot * n + col] == 0) {
                throw std::runtime_error("Singular Gauss-Newton IK system");
            }
            if (pivot != col) {
                for (int k = 0; k < n; ++k) {
                    std::swap(a[col * n + k], a[pivot * n + k]);
                }
                std::swap(b[col], b[pivot]);
            }
            const double diagonal = a[col * n + col];
            for (int r = col + 1; r < n; ++r) {
                const double factor = a[r * n + col] / diagonal;
                if (factor == 0) continue;
                for (int k = col; k < n; ++k) {
                    a[r * n + k] -= factor * a[col * n + k];
                }
                b[r] -= factor * b[col];
            }
        }
        for (int r = n - 1; r >= 0; --r) {
            double sum = b[r];
            for (int k = r + 1; k < n; ++k) sum -= a[r * n + k] * b[k];
            b[r] = sum / a[r * n + r];
        }
    }

    // Levenberg-Marquardt step that also drives the constraint errors to
    // zero (Newton on the constraints), with q at an active bound held
    // fixed when the step pushes them outside.
    void solveStep(const SimTK::State& state, const std::vector<int>& active,
            const std::vector<double>& jacobian,
            const std::vector<double>& residual,
            const std::vector<double>& constraintJacobian,
            const std::vector<double>& constraintResidual, double lambda,
            std::vector<double>& step) const {
        const int na = (int) active.size();
        const int nr = (int) residual.size();
        const int nc = (int) constraintResidual.size();
        const Vector& q = state.getQ();
        std::vector<double> hessian(na * na, 0.0), gradient(na, 0.0);
        for (int r = 0; r < nr; ++r) {
            const double* jacobianRow = &jacobian[r * na];
            for (int a = 0; a < na; ++a) {
                if (jacobianRow[a] == 0) continue;
                gradient[a] += jacobianRow[a] * residual[r];
                for (int b = 0; b < na; ++b) {
                    hessian[a * na + b] += jacobianRow[a] * jacobianRow[b];
                }
            }
        }
        std::vector<bool> fixed(na, false);
        const int n = na + nc;
        std::vector<double> kkt(n * n), solution(n);
        for (int pass = 0; pass < na + 1; ++pass) {
            std::fill(kkt.begin(), kkt.end(), 0.0);
            for (int a = 0; a < na; ++a) {
                if (fixed[a]) {
                    kkt[a * n + a] = 1;
                    solution[a] = 0;
                    continue;
                }
                for (int b = 0; b < na; ++b) {
                    if (!fixed[b]) kkt[a * n + b] = hessian[a * na + b];
                }
                kkt[a * n + a] = hessian[a * na + a] * (1 + lambda) +
                    lambda * 1e-6 + 1e-12;
                solution[a] = -gradient[a];
            }
            for (int c = 0; c < nc; ++c) {
                for (int k = 0; k < na; ++k) {
                    const double value = fixed[k] ? 0 :
                        constraintJacobian[c * na + k];
                    kkt[(na + c) * n + k] = value;
                    kkt[k * n + na + c] = value;
                }
                kkt[(na + c) * n + na + c] = -1e-12;
                solution[na + c] = -constraintResidual[c];
            }
            solveDense(kkt, solution, n);
            for (int k = 0; k < na; ++k) step[k] = solution[k];
            bool changed = false;
            for (int k = 0; k < na; ++k) {
                if (fixed[k]) continue;
                const int qi = active[k];
                const bool atLower = q[qi] <= lower[qi] && step[k] < 0;
                const bool atUpper = q[qi] >= upper[qi] && step[k] > 0;
                if (atLower || atUpper) {
                    fixed[k] = true;
                    changed = true;
                }
            }
            if (!changed) break;
        }
    }
};

// ---------------------------------------------------------------------
// Evaluation
// ---------------------------------------------------------------------

// Runs one evaluation. Returns 0 on success, 1 for a setup error and 2 for
// an IK error, with the reason in message. All OpenSim objects are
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
    statistics = Statistics();
    const auto setupStart = std::chrono::steady_clock::now();
    std::unique_ptr<Model> model;
    std::string taskKey;
    try {
        const std::string key = fileKey(modelFile);
        if (!baseModel || key != baseModelKey) {
            baseModel.reset(new Model(modelFile));
            // Forces do not change marker positions or the IK problem
            baseModel->updForceSet().clearAndDestroy();
            baseModel->finalizeFromProperties();
            baseModelKey = key;
        }
        std::ostringstream referenceKey;
        referenceKey << fileKey(markerFile);
        for (const std::string& name : markerNames) {
            referenceKey << "|" << name;
        }
        if (!markersReference || referenceKey.str() != markersReferenceKey) {
            // makeJmpMarkerRef.m
            Set<MarkerWeight> markerWeights;
            for (const std::string& name : markerNames) {
                markerWeights.cloneAndAppend(MarkerWeight(name, 1.0));
            }
            markersReference.reset(new MarkersReference(markerFile,
                markerWeights));
            markersReference->setMarkerWeightSet(markerWeights);
            markersReferenceKey = referenceKey.str();
        }
        std::ostringstream task;
        task << baseModelKey << "#" << markersReferenceKey << "#"
             << timing[0];
        taskKey = task.str();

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
        removeNonUsedMarkers(*model, markerNames);
    } catch (const std::exception& error) {
        message = error.what();
        return 1;
    }

    statistics.setupSeconds = secondsSince(setupStart);
    const auto ikStart = std::chrono::steady_clock::now();
    // computeInverseKinematicsSquaredError.m
    try {
        SimTK::State& state = model->initSystem();
        const SimTK::Vec2 validTimeRange =
            markersReference->getValidTimeRange();
        state.setTime(std::isnan(timing[0]) ? validTimeRange[0] :
            timing[0]);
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

        model->getMultibodySystem().realize(state, Stage::Time);
        model->getMultibodySystem().prescribeQ(state);
        const SimTK::State defaultState = state;
        GaussNewtonIk solver(*model, state, *markersReference);
        solver.setObservations(*markersReference, state.getTime());

        // First frame: warm start from the last solution of this task, or
        // assemble with OpenSim as computeInverseKinematicsSquaredError.m
        bool solved = false;
        auto cached = firstFrameSolutions.find(taskKey);
        if (cached != firstFrameSolutions.end() &&
                cached->second.size() == state.getNQ()) {
            try {
                state.updQ() = cached->second;
                solver.solve(state);
                solved = true;
            } catch (const std::exception&) {}
        }
        if (!solved) {
            statistics.coldStart = 1;
            SimTK::State assembleState = defaultState;
            // A copied State is only realized through Stage::Model
            model->getMultibodySystem().realize(assembleState,
                Stage::Position);
            SimTK::Array_<CoordinateReference> coordinateReferences;
            InverseKinematicsSolver ikSolver(*model, *markersReference,
                coordinateReferences);
            if (!std::isnan(accuracy)) ikSolver.setAccuracy(accuracy);
            ikSolver.assemble(assembleState);
            if (ikSolver.getNumMarkersInUse() != solver.getNumMarkers()) {
                throw std::runtime_error("Marker count differs from "
                    "OpenSim's InverseKinematicsSolver");
            }
            for (int i = 0; i < solver.getNumMarkers(); ++i) {
                if (ikSolver.getMarkerNameForIndex(i) !=
                        solver.getMarkerName(i)) {
                    throw std::runtime_error("Marker order differs from "
                        "OpenSim's InverseKinematicsSolver");
                }
            }
            state.updQ() = assembleState.getQ();
            solver.solve(state);
        }
        firstFrameSolutions[taskKey] = state.getQ();

        const int numMarkers = solver.getNumMarkers();
        const double scale = std::sqrt(static_cast<double>(numMarkers));
        std::vector<double> markerErrors;
        int frameCounter = 0;
        // Solutions and times of the two previous frames, for a linear
        // predictor of the next frame's starting point
        Vector previousQ, olderQ;
        double previousTime = 0, olderTime = 0;
        for (int i = 1; i <= numFrames; ++i) {
            if (i > 1) {
                const double time = state.getTime();
                solver.setObservations(*markersReference, time);
                bool predicted = false;
                if (i > 2 && previousTime > olderTime) {
                    const double ratio =
                        (time - previousTime) / (previousTime - olderTime);
                    state.updQ() = previousQ + ratio * (previousQ - olderQ);
                    try {
                        solver.solve(state);
                        predicted = true;
                    } catch (const std::exception&) {}
                }
                if (!predicted) {
                    // Start from the previous frame, as track() does
                    state.updQ() = previousQ;
                    solver.solve(state);
                }
            }
            olderQ = previousQ;
            olderTime = previousTime;
            previousQ = state.getQ();
            previousTime = state.getTime();
            solver.markerErrors(state, markerErrors);
            // calculateFrameSquaredError.m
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
        statistics.frames = frameCounter;
        statistics.ikSeconds = secondsSince(ikStart);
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
    if (nlhs > 1) {
        const double values[] = {statistics.iterations,
            statistics.rejectedSteps, statistics.frames,
            statistics.coldStart, statistics.setupSeconds,
            statistics.ikSeconds, statistics.linearizeSeconds,
            statistics.stepSeconds, statistics.evaluateSeconds};
        plhs[1] = mxCreateDoubleMatrix(1, 9, mxREAL);
        std::copy(values, values + 9, mxGetPr(plhs[1]));
    }
}
