// This file is part of the NMSM Pipeline, see file for full license.
//
// Ground Contact Personalization (GCP) task cost, the C++ version of
// calcGroundContactPersonalizationTaskCost.m and everything it calls:
// unpacking the design variables, the resting spring length, electrical
// center and force plate rotation adjustments of the experimental moments,
// the B-spline foot kinematics (calcGCPJointKinematics.m), the foot and
// spring marker kinematics (the pointKinematics MEX), the spring contact
// model (ModelCalculation/*.m), the gaussian neighbor weights, and every
// cost term in calcCost.
//
// The core has no MATLAB array API in it: GcpProblem holds all problem
// data (fill it, then call prepareGcpProblem), FootKinematics the OpenSim
// model of one foot, and evaluateGcpCost returns the cost row vector.
// GcpModeledValues.cpp is the MEX wrapper. Windows only (MATLAB's BLAS
// and LAPACK names below have no trailing underscore there).
//
// Matching MATLAB bit for bit needs MATLAB's own numerical libraries:
//  - matrix products, mldivide (least squares) and matrix-vector products
//    use MATLAB's BLAS and LAPACK (libmwblas, libmwlapack), called the
//    same way MATLAB calls them,
//  - tanh, cosh, log, exp and power use MATLAB's scalar math library
//    (libmwmathutil, the functions MATLAB Coder generated code uses),
//  - sum() is reproduced in matlabSum (see there).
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

#ifndef NMSM_GCP_COST_H
#define NMSM_GCP_COST_H

#include <OpenSim/OpenSim.h>
#include "mwmathutil.h"
#include <algorithm>
#include <cmath>
#include <initializer_list>
#include <cstddef>
#include <limits>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

#ifdef _MSC_VER
#pragma comment(lib, "libmwblas.lib")
#pragma comment(lib, "libmwlapack.lib")
#pragma comment(lib, "libmwmathutil.lib")
#endif

// MATLAB's BLAS and LAPACK functions (as declared in MATLAB's blas.h and
// lapack.h, which cannot be included together with Simbody's
// SimTKlapack.h). On Windows they have no trailing underscore, so they
// do not clash with Simbody's own dgemm_ and friends.
extern "C" {
void dgemm(const char* transa, const char* transb, const std::ptrdiff_t* m,
    const std::ptrdiff_t* n, const std::ptrdiff_t* k, const double* alpha,
    const double* a, const std::ptrdiff_t* lda, const double* b,
    const std::ptrdiff_t* ldb, const double* beta, double* c,
    const std::ptrdiff_t* ldc);
void dgemv(const char* trans, const std::ptrdiff_t* m,
    const std::ptrdiff_t* n, const double* alpha, const double* a,
    const std::ptrdiff_t* lda, const double* x, const std::ptrdiff_t* incx,
    const double* beta, double* y, const std::ptrdiff_t* incy);
void dtrsm(const char* side, const char* uplo, const char* transa,
    const char* diag, const std::ptrdiff_t* m, const std::ptrdiff_t* n,
    const double* alpha, const double* a, const std::ptrdiff_t* lda,
    double* b, const std::ptrdiff_t* ldb);
void dgeqp3(const std::ptrdiff_t* m, const std::ptrdiff_t* n, double* a,
    const std::ptrdiff_t* lda, std::ptrdiff_t* jpvt, double* tau,
    double* work, const std::ptrdiff_t* lwork, std::ptrdiff_t* info);
void dormqr(const char* side, const char* trans, const std::ptrdiff_t* m,
    const std::ptrdiff_t* n, const std::ptrdiff_t* k, const double* a,
    const std::ptrdiff_t* lda, const double* tau, double* c,
    const std::ptrdiff_t* ldc, double* work, const std::ptrdiff_t* lwork,
    std::ptrdiff_t* info);
}

namespace gcp {

// ------------------------------------------------------------------------
// MATLAB arithmetic

inline double mTanh(double x) { return muDoubleScalarTanh(x); }
inline double mCosh(double x) { return muDoubleScalarCosh(x); }
inline double mLog(double x) { return muDoubleScalarLog(x); }
inline double mExp(double x) { return muDoubleScalarExp(x); }
inline double mPower(double x, double y) { return muDoubleScalarPower(x, y); }

// sum() of a double row vector. MATLAB adds short vectors in order and
// longer ones in four interleaved partial sums (element i goes to partial
// sum mod(i - 1, 4)) that are then added in order. Found by probing
// R2025a on an AVX2 machine; other MATLAB versions or CPUs may differ.
inline double matlabSum(const double* values, std::size_t n) {
    if (n < 44) {
        double total = 0;
        for (std::size_t i = 0; i < n; ++i) total = total + values[i];
        return total;
    }
    double partial[4] = {0, 0, 0, 0};
    for (std::size_t i = 0; i < n; ++i) {
        partial[i % 4] = partial[i % 4] + values[i];
    }
    return ((partial[0] + partial[1]) + partial[2]) + partial[3];
}

// C = A * B with A m x k and B k x n, all column-major (MATLAB's A * B)
inline void matrixProduct(const double* a, const double* b, double* c,
        std::ptrdiff_t m, std::ptrdiff_t k, std::ptrdiff_t n) {
    char transpose = 'N';
    double one = 1.0, zero = 0.0;
    std::ptrdiff_t lda = m > 0 ? m : 1, ldb = k > 0 ? k : 1;
    if (m == 0 || n == 0) return;
    if (k == 0) {
        for (std::ptrdiff_t i = 0; i < m * n; ++i) c[i] = 0;
        return;
    }
    dgemm(&transpose, &transpose, &m, &n, &k, &one, const_cast<double*>(a),
        &lda, const_cast<double*>(b), &ldb, &zero, c, &lda);
}

// y = A * x with A m x n and x a column vector (MATLAB's A * x)
inline void matrixVectorProduct(const double* a, const double* x, double* y,
        std::ptrdiff_t m, std::ptrdiff_t n) {
    char transpose = 'N';
    double one = 1.0, zero = 0.0;
    std::ptrdiff_t lda = m > 0 ? m : 1, increment = 1;
    if (m == 0) return;
    if (n == 0) {
        for (std::ptrdiff_t i = 0; i < m; ++i) y[i] = 0;
        return;
    }
    dgemv(&transpose, &m, &n, &one, const_cast<double*>(a), &lda,
        const_cast<double*>(x), &increment, &zero, y, &increment);
}
// MATLAB's A \ B for a full m x n matrix A with m ~= n: QR with column
// pivoting (dgeqp3), Q' * B (dormqr), the numerical rank from the
// diagonal of R with tolerance max(m, n) * eps(abs(R(1, 1))), and a
// triangular solve (dtrsm) on the first rank rows, with the other unknowns
// zero (MATLAB's basic solution). The factorization is done once and
// applied to every right-hand side. MKL's results depend on its thread
// count, so the factorization must be done in the process (and with the
// computational thread count) that solves, as MATLAB does.
class LeastSquares {
public:
    LeastSquares() = default;
    void initialize(const std::vector<double>& matrix, std::ptrdiff_t m,
            std::ptrdiff_t n) {
        m_ = m;
        n_ = n;
        lda_ = m_ > 0 ? m_ : 1;
        factors_ = matrix;
        pivots_.assign(n_, 0);
        tau_.assign(std::min(m_, n_), 0.0);
        std::ptrdiff_t lwork = -1, info = 0;
        double workSize = 0;
        dgeqp3(&m_, &n_, factors_.data(), &lda_, pivots_.data(),
            tau_.data(), &workSize, &lwork, &info);
        lwork = static_cast<std::ptrdiff_t>(workSize);
        std::vector<double> work(lwork > 1 ? lwork : 1);
        dgeqp3(&m_, &n_, factors_.data(), &lda_, pivots_.data(),
            tau_.data(), work.data(), &lwork, &info);
        if (info != 0) throw std::runtime_error("QR factorization failed");
        rank_ = 0;
        const std::ptrdiff_t k = std::min(m_, n_);
        if (k > 0) {
            const double first = std::fabs(factors_[0]);
            const double tolerance = static_cast<double>(std::max(m_, n_)) *
                (std::nextafter(first,
                    std::numeric_limits<double>::infinity()) - first);
            while (rank_ < k && std::fabs(factors_[rank_ * lda_ + rank_]) >
                    tolerance) {
                ++rank_;
            }
        }
    }

    std::ptrdiff_t rows() const { return m_; }
    std::ptrdiff_t columns() const { return n_; }

    // X (n x nrhs) = A \ B (B is m x nrhs), column-major
    void solve(const double* b, std::ptrdiff_t nrhs, double* x) const {
        std::vector<double> c(b, b + m_ * nrhs);
        std::ptrdiff_t reflectors = std::min(m_, n_), lwork = -1, info = 0;
        char side = 'L', transpose = 'T';
        double workSize = 0;
        dormqr(&side, &transpose, &m_, &nrhs, &reflectors, factors_.data(),
            &lda_, tau_.data(), c.data(), &lda_, &workSize, &lwork, &info);
        lwork = static_cast<std::ptrdiff_t>(workSize);
        std::vector<double> work(lwork > 1 ? lwork : 1);
        dormqr(&side, &transpose, &m_, &nrhs, &reflectors, factors_.data(),
            &lda_, tau_.data(), c.data(), &lda_, work.data(), &lwork, &info);
        if (info != 0) throw std::runtime_error("Applying Q' failed");
        char upper = 'U', noTranspose = 'N', nonUnit = 'N';
        double one = 1.0;
        std::ptrdiff_t rank = rank_;
        if (rank > 0 && nrhs > 0) {
            dtrsm(&side, &upper, &noTranspose, &nonUnit, &rank, &nrhs, &one,
                factors_.data(), &lda_, c.data(), &lda_);
        }
        std::fill(x, x + n_ * nrhs, 0.0);
        for (std::ptrdiff_t column = 0; column < nrhs; ++column) {
            for (std::ptrdiff_t i = 0; i < rank; ++i) {
                x[pivots_[i] - 1 + n_ * column] = c[i + m_ * column];
            }
        }
    }

private:
    std::ptrdiff_t m_ = 0, n_ = 0, lda_ = 1, rank_ = 0;
    std::vector<double> factors_, tau_;
    std::vector<std::ptrdiff_t> pivots_;
};

// calcBSplineDerivative(time, data, 2, 25) for one row of data:
// Np * (N \ data').
class BSplineDerivative {
public:
    // positionMatrix (N) and velocityMatrix (Np) are numPoints x numNodes
    void initialize(const std::vector<double>& positionMatrix,
            const std::vector<double>& velocityMatrix,
            std::ptrdiff_t numPoints, std::ptrdiff_t numNodes) {
        fit_.initialize(positionMatrix, numPoints, numNodes);
        velocity_ = velocityMatrix;
    }

    // derivative = Np * (N \ data), data and derivative have numPoints
    void apply(const double* data, double* derivative) const {
        std::vector<double> nodes(fit_.columns());
        fit_.solve(data, 1, nodes.data());
        matrixVectorProduct(velocity_.data(), nodes.data(), derivative,
            fit_.rows(), fit_.columns());
    }

private:
    LeastSquares fit_;
    std::vector<double> velocity_;
};


// ------------------------------------------------------------------------
// Problem data

// Cost term types, in the order of calcCost's switch
enum CostType {
    MarkerPosition = 1, MarkerSlope, Rotation, Translation,
    KinematicPeriodicity, VerticalGrf, VerticalGrfSlope, HorizontalGrf,
    HorizontalGrfSlope, GroundReactionMoment, GroundReactionMomentSlope,
    SpringConstantMean, NeighborSpringConstant,
    ElectricalCenterRegularization, ForcePlateRotationRegularization
};

struct CostTerm {
    int type = 0;
    double maxAllowableError = 1;
    // electrical_center_regularization axes (x, y, z)
    bool axes[3] = {true, true, true};
};

// Points fixed on bodies of the foot model (pointKinematics inputs)
struct PointSet {
    std::vector<double> locations;  // 3 x numPoints, column per point
    std::vector<int> bodies;        // BodySet indices
    std::size_t size() const { return bodies.size(); }
};

// One contact surface (inputs.surfaces{foot})
struct Surface {
    std::string modelFile;  // footModel_<foot>.osim, absolute path
    std::vector<std::string> coordinateLabels;
    PointSet footMarkers;   // in fieldnames(markerNames) order
    PointSet springMarkers;
    int midfootIndex = -1;  // footMarkers index of midfootSuperior
    std::ptrdiff_t numFrames = 0, numNodes = 0;
    std::vector<double> time;
    std::vector<double> positionMatrix;  // numFrames x numNodes
    std::vector<double> velocityMatrix;  // numFrames x numNodes
    // jointKinematicsBSplines.position \ experimentalJointPositions'
    std::vector<double> nodes;           // numNodes x 7
    std::vector<double> bSplineCoefficients;  // numNodes x 7
    std::vector<double> experimentalJointPositions;  // 7 x numFrames
    std::vector<double> experimentalForces;   // 3 x numFrames, as parsed
    std::vector<double> costForces;  // rotated when the rotation is used
    std::vector<double> experimentalMoments;  // 3 x numFrames
    std::vector<double> forcesSlope, momentsSlope;  // 3 x numFrames
    // 3 x numFrames x numMarkers
    std::vector<double> markerPositions, markerVelocities;
    double electricalCenterShift[3] = {0, 0, 0};
    double forcePlateRotation = 0;
    std::vector<double> rotationMatrix;  // 3 x 3 (of forcePlateRotation)
    double beltSpeed = 0;
    BSplineDerivative slope;  // calcBSplineDerivative(time, ., 2, 25)
};

struct GcpProblem {
    bool designVariables[10] = {};
    std::vector<double> springConstants;
    double dampingFactor = 0, dynamicFrictionCoefficient = 0,
        viscousFrictionCoefficient = 0, restingSpringLength = 0;
    double latchingVelocity = 0;
    double neighborStandardDeviation = 0;
    std::vector<CostTerm> costTerms;  // enabled terms only, in order
    std::vector<Surface> surfaces;
};

// Computes the per-task values every evaluation reuses: the experimental
// B-spline nodes of calcGCPJointKinematics and the rotated experimental
// forces. Call it after filling the problem, in the process that
// evaluates the cost (see LeastSquares).
inline void prepareGcpProblem(GcpProblem& problem) {
    for (Surface& surface : problem.surfaces) {
        const std::ptrdiff_t T = surface.numFrames;
        // jointKinematicsBSplines.position \ experimentalJointPositions'
        LeastSquares fit;
        fit.initialize(surface.positionMatrix, T, surface.numNodes);
        std::vector<double> transposed(T * 7);
        for (std::ptrdiff_t i = 0; i < T; ++i) {
            for (int k = 0; k < 7; ++k) {
                transposed[i + T * k] =
                    surface.experimentalJointPositions[k + 7 * i];
            }
        }
        surface.nodes.assign(surface.numNodes * 7, 0.0);
        fit.solve(transposed.data(), 7, surface.nodes.data());
        // rotateGroundReactions, with the rotation from the inputs
        surface.costForces = surface.experimentalForces;
        if (problem.designVariables[9]) {
            matrixProduct(surface.rotationMatrix.data(),
                surface.experimentalForces.data(), surface.costForces.data(),
                3, 3, T);
        }
    }
}

// ------------------------------------------------------------------------
// Foot model kinematics, as the pointKinematics MEX computes them

class FootKinematics {
public:
    FootKinematics(const std::string& modelFile,
            const std::vector<std::string>& coordinateLabels) {
        model_.reset(new OpenSim::Model(modelFile));
        state_ = &model_->initSystem();
        for (std::size_t k = 0; k < coordinateLabels.size(); ++k) {
            const OpenSim::Coordinate& coordinate =
                model_->getCoordinateSet().get(coordinateLabels[k]);
            // Locked coordinates are left at their default values
            if (!coordinate.get_locked()) {
                coordinates_.push_back(&coordinate);
                columns_.push_back(static_cast<int>(k));
            }
        }
        numLabels_ = coordinateLabels.size();
    }

    std::size_t numLabels() const { return numLabels_; }

    // q and qp are numFrames x numLabels. For every frame and set, writes
    // positions and velocities numFrames x 3 x numPoints (the MEX output).
    void compute(const std::vector<double>& time, const double* q,
            const double* qp, std::ptrdiff_t numFrames,
            const std::vector<const PointSet*>& sets,
            const std::vector<double*>& positions,
            const std::vector<double*>& velocities) {
        OpenSim::BodySet& bodySet = model_->updBodySet();
        std::vector<std::vector<const OpenSim::Body*>> bodies(sets.size());
        for (std::size_t s = 0; s < sets.size(); ++s) {
            for (int index : sets[s]->bodies) {
                bodies[s].push_back(&bodySet.get(index));
            }
        }
        const OpenSim::SimbodyEngine& engine = model_->getSimbodyEngine();
        for (std::ptrdiff_t i = 0; i < numFrames; ++i) {
            state_->setTime(time[i]);
            for (std::size_t c = 0; c < coordinates_.size(); ++c) {
                const std::ptrdiff_t index = columns_[c] * numFrames + i;
                coordinates_[c]->setValue(*state_, q[index], false);
                coordinates_[c]->setSpeedValue(*state_, qp[index]);
            }
            model_->realizeVelocity(*state_);
            for (std::size_t s = 0; s < sets.size(); ++s) {
                const PointSet& set = *sets[s];
                for (std::size_t j = 0; j < set.size(); ++j) {
                    SimTK::Vec3 local(set.locations[3 * j],
                        set.locations[3 * j + 1], set.locations[3 * j + 2]);
                    SimTK::Vec3 position, velocity;
                    engine.getPosition(*state_, *bodies[s][j], local,
                        position);
                    engine.getVelocity(*state_, *bodies[s][j], local,
                        velocity);
                    for (int c = 0; c < 3; ++c) {
                        positions[s][i + numFrames * (c + 3 * j)] =
                            position[c];
                        velocities[s][i + numFrames * (c + 3 * j)] =
                            velocity[c];
                    }
                }
            }
        }
    }

private:
    std::unique_ptr<OpenSim::Model> model_;
    SimTK::State* state_ = nullptr;
    std::vector<const OpenSim::Coordinate*> coordinates_;
    std::vector<int> columns_;
    std::size_t numLabels_ = 0;
};

// ------------------------------------------------------------------------
// Cost evaluation

namespace detail {

// Design variables after unpackValues and the static fill-ins
struct Values {
    std::vector<double> springConstants;
    double dampingFactor, dynamicFrictionCoefficient,
        viscousFrictionCoefficient, restingSpringLength;
    std::vector<std::vector<double>> bSplineCoefficients;
    std::vector<double> electricalCenter[3];
    std::vector<double> forcePlateRotation;
};

inline Values unpackValues(const GcpProblem& problem, const double* values,
        std::size_t numValues) {
    Values out;
    std::size_t start = 0;
    auto take = [&](std::size_t count) {
        if (start + count > numValues) {
            throw std::runtime_error("Too few design variable values");
        }
        const double* first = values + start;
        start += count;
        return first;
    };
    const bool* dv = problem.designVariables;
    const std::size_t numSurfaces = problem.surfaces.size();
    if (dv[0]) {
        const std::size_t n = problem.springConstants.size();
        const double* v = take(n);
        out.springConstants.resize(n);
        for (std::size_t i = 0; i < n; ++i) {
            out.springConstants[i] = 1000 * v[i];
        }
    } else {
        out.springConstants = problem.springConstants;
    }
    out.dampingFactor = dv[1] ? *take(1) : problem.dampingFactor;
    out.dynamicFrictionCoefficient = dv[2] ? *take(1) :
        problem.dynamicFrictionCoefficient;
    out.viscousFrictionCoefficient = dv[3] ? *take(1) :
        problem.viscousFrictionCoefficient;
    out.restingSpringLength = dv[4] ? *take(1) :
        problem.restingSpringLength;
    out.bSplineCoefficients.resize(numSurfaces);
    for (std::size_t s = 0; s < numSurfaces; ++s) {
        const Surface& surface = problem.surfaces[s];
        if (dv[5]) {
            const std::size_t n = surface.bSplineCoefficients.size();
            const double* v = take(n);
            out.bSplineCoefficients[s].assign(v, v + n);
        } else {
            out.bSplineCoefficients[s] = surface.bSplineCoefficients;
        }
    }
    for (int axis = 0; axis < 3; ++axis) {
        out.electricalCenter[axis].resize(numSurfaces);
        for (std::size_t s = 0; s < numSurfaces; ++s) {
            out.electricalCenter[axis][s] = dv[6 + axis] ? *take(1) :
                problem.surfaces[s].electricalCenterShift[axis];
        }
    }
    out.forcePlateRotation.resize(numSurfaces);
    for (std::size_t s = 0; s < numSurfaces; ++s) {
        out.forcePlateRotation[s] = dv[9] ? *take(1) :
            problem.surfaces[s].forcePlateRotation;
    }
    return out;
}

// cross(a, b) for 3-vectors, as MATLAB's cross.m
inline void cross(const double* a, const double* b, double* c) {
    c[0] = a[1] * b[2] - a[2] * b[1];
    c[1] = a[2] * b[0] - a[0] * b[2];
    c[2] = a[0] * b[1] - a[1] * b[0];
}

inline bool hasType(const GcpProblem& problem, std::initializer_list<int>
        types) {
    for (const CostTerm& term : problem.costTerms) {
        for (int type : types) {
            if (term.type == type) return true;
        }
    }
    return false;
}

// calcGCPModeledValues.m output for one foot
struct ModeledValues {
    std::vector<double> jointPositions;  // 7 x numFrames
    std::vector<double> markerPositions, markerVelocities;  // T x 3 x nM
    std::vector<double> verticalGrf, anteriorGrf, lateralGrf;
    std::vector<double> xGrfMoment, yGrfMoment, zGrfMoment;
    std::vector<double> neighborErrors;  // numFrames x numSprings
};

// The parts of calcGCPModeledValues.m the enabled cost terms need
inline ModeledValues calcModeledValues(const GcpProblem& problem,
        std::size_t surfaceIndex, const Values& values,
        FootKinematics& kinematics) {
    const Surface& surface = problem.surfaces[surfaceIndex];
    const std::ptrdiff_t T = surface.numFrames;
    const std::ptrdiff_t numNodes = surface.numNodes;
    const std::size_t numSprings = values.springConstants.size();
    const std::size_t numMarkers = surface.footMarkers.size();
    ModeledValues out;

    // calcGCPJointKinematics.m
    const std::vector<double>& deviation =
        values.bSplineCoefficients[surfaceIndex];
    std::vector<double> fittedNodes(surface.nodes.size());
    for (std::size_t i = 0; i < fittedNodes.size(); ++i) {
        fittedNodes[i] = surface.nodes[i] * deviation[i];
    }
    std::vector<double> q(T * 7), qp(T * 7);  // numFrames x 7
    matrixProduct(surface.positionMatrix.data(), fittedNodes.data(),
        q.data(), T, numNodes, 7);
    matrixProduct(surface.velocityMatrix.data(), fittedNodes.data(),
        qp.data(), T, numNodes, 7);
    out.jointPositions.resize(7 * T);
    for (std::ptrdiff_t i = 0; i < T; ++i) {
        for (int k = 0; k < 7; ++k) {
            out.jointPositions[k + 7 * i] = q[i + T * k];
        }
    }

    const bool needMoments = hasType(problem, {GroundReactionMoment,
        GroundReactionMomentSlope});
    const bool needHorizontal = needMoments || hasType(problem,
        {HorizontalGrf, HorizontalGrfSlope});
    const bool needNeighbor = hasType(problem, {NeighborSpringConstant});
    const bool needVertical = needHorizontal || needNeighbor || hasType(
        problem, {VerticalGrf, VerticalGrfSlope});
    const bool needMarkers = needMoments || hasType(problem,
        {MarkerPosition, MarkerSlope});

    // Foot and spring marker kinematics (pointKinematics MEX)
    std::vector<const PointSet*> sets;
    std::vector<double*> positions, velocities;
    if (needMarkers) {
        out.markerPositions.assign(T * 3 * numMarkers, 0.0);
        out.markerVelocities.assign(T * 3 * numMarkers, 0.0);
        sets.push_back(&surface.footMarkers);
        positions.push_back(out.markerPositions.data());
        velocities.push_back(out.markerVelocities.data());
    }
    std::vector<double> springPositions, springVelocities;
    if (needVertical) {
        if (numSprings > surface.springMarkers.size()) {
            throw std::runtime_error("More spring constants than spring "
                "markers");
        }
        springPositions.assign(T * 3 * surface.springMarkers.size(), 0.0);
        springVelocities.assign(springPositions.size(), 0.0);
        sets.push_back(&surface.springMarkers);
        positions.push_back(springPositions.data());
        velocities.push_back(springVelocities.data());
    }
    if (!sets.empty()) {
        if (kinematics.numLabels() != 7) {
            throw std::runtime_error("The foot model must have 7 "
                "coordinates");
        }
        kinematics.compute(surface.time, q.data(), qp.data(), T, sets,
            positions, velocities);
    }
    if (!needVertical) return out;

    // Spring forces, frame by frame
    const double springLength = values.restingSpringLength;
    const double damping = values.dampingFactor;
    out.verticalGrf.assign(T, 0.0);
    if (needHorizontal) {
        out.anteriorGrf.assign(T, 0.0);
        out.lateralGrf.assign(T, 0.0);
    }
    if (needMoments) {
        out.xGrfMoment.assign(T, 0.0);
        out.yGrfMoment.assign(T, 0.0);
        out.zGrfMoment.assign(T, 0.0);
    }
    if (needNeighbor) out.neighborErrors.assign(T * numSprings, 0.0);
    std::vector<double> springForces(3 * numSprings);
    std::vector<double> weights(needNeighbor ? numSprings * numSprings : 0);
    auto springValue = [&](const std::vector<double>& data,
            std::ptrdiff_t frame, int axis, std::size_t spring) {
        return data[frame + T * (axis + 3 * spring)];
    };
    for (std::ptrdiff_t i = 0; i < T; ++i) {
        std::fill(springForces.begin(), springForces.end(), 0.0);
        // calcModeledVerticalGroundReactionForce.m
        double verticalGrf = 0;
        for (std::size_t j = 0; j < numSprings; ++j) {
            double height = springValue(springPositions, i, 1, j);
            const double verticalVelocity =
                springValue(springVelocities, i, 1, j);
            const double klow = 1e-1;
            const double h = 1e-3;
            const double c = 1e-3;
            const double ymax = 1e-2;
            const double Kval = values.springConstants[j];
            height = height - springLength;
            height = 0.7 * mTanh((1 / 0.7) * height);
            const double v = 1.0 * ((Kval + klow) / (Kval - klow));
            const double s = 1.0 * ((Kval - klow) / 2);
            const double constant = -s * (v * ymax - c * mLog(mCosh(
                (ymax + h) / c)));
            const double freglyVerticalGrf = -s * (v * height - c * mLog(
                mCosh((height + h) / c))) - constant;
            springForces[3 * j + 1] = freglyVerticalGrf * (1 - damping *
                verticalVelocity);
            verticalGrf = verticalGrf + springForces[3 * j + 1];
        }
        out.verticalGrf[i] = verticalGrf;
        // calcModeledHorizontalGroundReactionForces.m
        if (needHorizontal) {
            const double slipOffset = 1e-4;
            double anteriorGrf = 0, lateralGrf = 0;
            for (std::size_t j = 0; j < numSprings; ++j) {
                const double springVerticalGrf = springForces[3 * j + 1];
                const double xVelocity = springValue(springVelocities, i,
                    0, j) + surface.beltSpeed;
                const double zVelocity = springValue(springVelocities, i,
                    2, j);
                double slipVelocity = mPower(xVelocity * xVelocity +
                    zVelocity * zVelocity, 0.5);
                if (slipVelocity < 1e-10) slipVelocity = 0;
                const double horizontalGrfMagnitude = springVerticalGrf * (
                    values.dynamicFrictionCoefficient * mTanh(slipVelocity /
                    problem.latchingVelocity) +
                    values.viscousFrictionCoefficient * slipVelocity);
                springForces[3 * j] = -xVelocity / (slipVelocity +
                    slipOffset) * horizontalGrfMagnitude;
                springForces[3 * j + 2] = -zVelocity / (slipVelocity +
                    slipOffset) * horizontalGrfMagnitude;
                anteriorGrf = anteriorGrf + springForces[3 * j];
                lateralGrf = lateralGrf + springForces[3 * j + 2];
            }
            out.anteriorGrf[i] = anteriorGrf;
            out.lateralGrf[i] = lateralGrf;
        }
        // calcModeledGroundReactionMoments.m, about the modeled midfoot
        // superior marker
        if (needMoments) {
            const double midfootX = out.markerPositions[i + T * (0 + 3 *
                surface.midfootIndex)];
            const double midfootZ = out.markerPositions[i + T * (2 + 3 *
                surface.midfootIndex)];
            double moment[3] = {0, 0, 0};
            for (std::size_t j = 0; j < numSprings; ++j) {
                const double offset[3] = {
                    springValue(springPositions, i, 0, j) - midfootX, 0,
                    springValue(springPositions, i, 2, j) - midfootZ};
                double springMoment[3];
                cross(offset, &springForces[3 * j], springMoment);
                for (int axis = 0; axis < 3; ++axis) {
                    moment[axis] = moment[axis] + springMoment[axis];
                }
            }
            out.xGrfMoment[i] = moment[0];
            out.yGrfMoment[i] = moment[1];
            out.zGrfMoment[i] = moment[2];
        }
        // Gaussian weights and calcSpringConstantsErrorFromNeighbors.m
        if (needNeighbor) {
            const double sd = problem.neighborStandardDeviation;
            std::fill(weights.begin(), weights.end(), 0.0);
            for (std::size_t j = 0; j < numSprings; ++j) {
                for (std::size_t k = j + 1; k < numSprings; ++k) {
                    const double dx = springValue(springPositions, i, 0, j)
                        - springValue(springPositions, i, 0, k);
                    const double dy = springValue(springPositions, i, 1, j)
                        - springValue(springPositions, i, 1, k);
                    const double dz = springValue(springPositions, i, 2, j)
                        - springValue(springPositions, i, 2, k);
                    const double weight = mExp(-1.0 / (2 * (sd * sd)) *
                        (dx * dx + dy * dy + dz * dz));
                    weights[j + numSprings * k] = weight;
                    weights[k + numSprings * j] = weight;
                }
            }
            for (std::size_t j = 0; j < numSprings; ++j) {
                double totalNeighborSpringValue = 0;
                double totalNeighborWeight = 0;
                for (std::size_t k = 0; k < numSprings; ++k) {
                    const double weight = weights[j + numSprings * k];
                    totalNeighborSpringValue = totalNeighborSpringValue +
                        weight * values.springConstants[k];
                    totalNeighborWeight = totalNeighborWeight + weight;
                }
                out.neighborErrors[i * numSprings + j] =
                    values.springConstants[j] - (totalNeighborSpringValue /
                    totalNeighborWeight);
            }
        }
    }
    return out;
}

// Appends sqrt(1 / length(rawCost)) * 1 / maxAllowableError * rawCost
inline void appendTerm(std::vector<double>& cost,
        const std::vector<double>& rawCost, double maxAllowableError) {
    const double scale = std::sqrt(1.0 / static_cast<double>(
        rawCost.size())) * 1 / maxAllowableError;
    for (double value : rawCost) cost.push_back(scale * value);
}

// calcCost in calcGroundContactPersonalizationTaskCost.m for one foot
inline void calcCost(const GcpProblem& problem, const Surface& surface,
        const std::vector<double>& moments, const ModeledValues& modeled,
        const Values& values, std::vector<double>& cost) {
    const std::ptrdiff_t T = surface.numFrames;
    const std::size_t numMarkers = surface.footMarkers.size();
    std::vector<double> rawCost;

    // Force and moment errors are computed once, when first needed
    std::vector<double> forceValueErrors, forceSlopeErrors;
    std::vector<double> momentValueErrors, momentSlopeErrors;
    std::vector<double> derivative(T);
    auto forceErrors = [&](bool slope) -> const std::vector<double>& {
        std::vector<double>& errors = slope ? forceSlopeErrors :
            forceValueErrors;
        if (!errors.empty()) return errors;
        errors.assign(3 * T, 0.0);
        const std::vector<double> zeros(T, 0.0);
        const std::vector<double>* modeledForces[3] = {
            modeled.anteriorGrf.empty() ? &zeros : &modeled.anteriorGrf,
            &modeled.verticalGrf,
            modeled.lateralGrf.empty() ? &zeros : &modeled.lateralGrf};
        for (int axis = 0; axis < 3; ++axis) {
            if (slope) {
                surface.slope.apply(modeledForces[axis]->data(),
                    derivative.data());
                for (std::ptrdiff_t i = 0; i < T; ++i) {
                    errors[axis + 3 * i] = surface.forcesSlope[axis + 3 * i]
                        - derivative[i];
                }
            } else {
                for (std::ptrdiff_t i = 0; i < T; ++i) {
                    errors[axis + 3 * i] = surface.costForces[axis + 3 * i]
                        - (*modeledForces[axis])[i];
                }
            }
        }
        return errors;
    };
    auto momentErrors = [&](bool slope) -> const std::vector<double>& {
        std::vector<double>& errors = slope ? momentSlopeErrors :
            momentValueErrors;
        if (!errors.empty()) return errors;
        errors.assign(3 * T, 0.0);
        const std::vector<double>* modeledMoments[3] = {
            &modeled.xGrfMoment, &modeled.yGrfMoment, &modeled.zGrfMoment};
        for (int axis = 0; axis < 3; ++axis) {
            if (slope) {
                surface.slope.apply(modeledMoments[axis]->data(),
                    derivative.data());
                for (std::ptrdiff_t i = 0; i < T; ++i) {
                    errors[axis + 3 * i] = surface.momentsSlope[axis + 3 * i]
                        - derivative[i];
                }
            } else {
                for (std::ptrdiff_t i = 0; i < T; ++i) {
                    errors[axis + 3 * i] = moments[axis + 3 * i] -
                        (*modeledMoments[axis])[i];
                }
            }
        }
        return errors;
    };

    for (const CostTerm& term : problem.costTerms) {
        rawCost.clear();
        switch (term.type) {
            case MarkerPosition:
            case MarkerSlope: {
                // calcFootMarkerPositionAndSlopeError.m
                const bool slope = term.type == MarkerSlope;
                const std::vector<double>& experimental = slope ?
                    surface.markerVelocities : surface.markerPositions;
                const std::vector<double>& model = slope ?
                    modeled.markerVelocities : modeled.markerPositions;
                for (std::size_t m = 0; m < numMarkers; ++m) {
                    for (std::ptrdiff_t i = 0; i < T; ++i) {
                        for (int axis = 0; axis < 3; ++axis) {
                            rawCost.push_back(std::fabs(experimental[axis +
                                3 * (i + T * m)] - model[i + T * (axis +
                                3 * m)]));
                        }
                    }
                }
                break;
            }
            case Rotation:
            case Translation: {
                const int first = term.type == Rotation ? 0 : 4;
                const int last = term.type == Rotation ? 4 : 7;
                for (std::ptrdiff_t i = 0; i < T; ++i) {
                    for (int k = first; k < last; ++k) {
                        rawCost.push_back(modeled.jointPositions[k + 7 * i]
                            - surface.experimentalJointPositions[k + 7 * i]);
                    }
                }
                break;
            }
            case KinematicPeriodicity: {
                // calcFootPositionPeriodicityError.m
                const double minimum[7] = {0.0175, 0.0175, 0.0175, 0.0175,
                    0.001, 0.001, 0.001};
                for (int k = 0; k < 7; ++k) {
                    const double difference = modeled.jointPositions[k] -
                        modeled.jointPositions[k + 7 * (T - 1)];
                    const double experimental = std::fabs(
                        surface.experimentalJointPositions[k] -
                        surface.experimentalJointPositions[k + 7 * (T - 1)]);
                    // max() ignores NaN
                    const double denominator = std::isnan(experimental) ||
                        experimental < minimum[k] ? minimum[k] :
                        experimental;
                    rawCost.push_back(difference / denominator);
                }
                break;
            }
            case VerticalGrf:
            case VerticalGrfSlope: {
                const std::vector<double>& errors = forceErrors(
                    term.type == VerticalGrfSlope);
                for (std::ptrdiff_t i = 0; i < T; ++i) {
                    rawCost.push_back(errors[1 + 3 * i]);
                }
                break;
            }
            case HorizontalGrf:
            case HorizontalGrfSlope: {
                const std::vector<double>& errors = forceErrors(
                    term.type == HorizontalGrfSlope);
                for (std::ptrdiff_t i = 0; i < T; ++i) {
                    rawCost.push_back(errors[3 * i]);
                    rawCost.push_back(errors[2 + 3 * i]);
                }
                break;
            }
            case GroundReactionMoment:
            case GroundReactionMomentSlope: {
                const std::vector<double>& errors = momentErrors(
                    term.type == GroundReactionMomentSlope);
                rawCost = errors;
                break;
            }
            case SpringConstantMean: {
                // calcSpringConstantsErrorFromMean.m
                const std::vector<double>& k = values.springConstants;
                const double mean = matlabSum(k.data(), k.size()) /
                    static_cast<double>(k.size());
                for (double value : k) rawCost.push_back(value - mean);
                break;
            }
            case NeighborSpringConstant: {
                const double m = term.maxAllowableError;
                for (double error : modeled.neighborErrors) {
                    rawCost.push_back(mPower(error / m, 4) * m);
                }
                break;
            }
            case ElectricalCenterRegularization: {
                // calcElectricalCenterShiftError.m
                rawCost.assign(3 * problem.surfaces.size(), 0.0);
                for (std::size_t s = 0; s < problem.surfaces.size(); ++s) {
                    for (int axis = 0; axis < 3; ++axis) {
                        if (term.axes[axis]) {
                            rawCost[3 * s + axis] =
                                values.electricalCenter[axis][s];
                        }
                    }
                }
                break;
            }
            case ForcePlateRotationRegularization:
                // calcForcePlateRotationError.m
                rawCost = values.forcePlateRotation;
                break;
            default:
                throw std::runtime_error("Unknown cost term type");
        }
        appendTerm(cost, rawCost, term.maxAllowableError);
    }
}

} // namespace detail

// calcGroundContactPersonalizationTaskCost.m. kinematics holds one
// FootKinematics per surface.
inline std::vector<double> evaluateGcpCost(const GcpProblem& problem,
        const double* values, std::size_t numValues,
        const std::vector<FootKinematics*>& kinematics) {
    using namespace detail;
    const Values unpacked = unpackValues(problem, values, numValues);
    const bool* dv = problem.designVariables;
    std::vector<double> cost;
    for (std::size_t s = 0; s < problem.surfaces.size(); ++s) {
        const Surface& surface = problem.surfaces[s];
        const std::ptrdiff_t T = surface.numFrames;
        // Experimental moments with the resting spring length, electrical
        // center shift and force plate rotation adjustments
        std::vector<double> moments = surface.experimentalMoments;
        const double* forces = surface.experimentalForces.data();
        const double restingOffset[3] = {0, -unpacked.restingSpringLength,
            0};
        double term[3];
        for (std::ptrdiff_t i = 0; i < T; ++i) {
            cross(restingOffset, forces + 3 * i, term);
            for (int axis = 0; axis < 3; ++axis) {
                moments[axis + 3 * i] = moments[axis + 3 * i] + term[axis];
            }
        }
        if (dv[6] || dv[7] || dv[8]) {
            const double shift[3] = {unpacked.electricalCenter[0][s],
                unpacked.electricalCenter[1][s],
                unpacked.electricalCenter[2][s]};
            for (std::ptrdiff_t i = 0; i < T; ++i) {
                cross(shift, forces + 3 * i, term);
                for (int axis = 0; axis < 3; ++axis) {
                    moments[axis + 3 * i] = moments[axis + 3 * i] +
                        term[axis];
                }
            }
        }
        if (dv[9]) {
            // rotateGroundReactions.m, with the rotation from the inputs
            std::vector<double> rotated(moments.size());
            matrixProduct(surface.rotationMatrix.data(), moments.data(),
                rotated.data(), 3, 3, T);
            moments.swap(rotated);
        }
        const ModeledValues modeled = calcModeledValues(problem, s,
            unpacked, *kinematics[s]);
        calcCost(problem, surface, moments, modeled, unpacked, cost);
    }
    return cost;
}

} // namespace gcp

#endif
