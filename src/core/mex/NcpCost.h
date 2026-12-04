// This file is part of the NMSM Pipeline, see file for full license.
//
// C++ implementation of the Neural Control Personalization (NCP) fmincon
// objective and its 'magnitude' normalization constraint, without any MATLAB
// API calls so it can be used outside a MEX file. It mirrors
//   computeNeuralControlCostFunction.m (fixed synergy vector and bilateral
//     symmetry value expansion)
//   calcNcpCost.m and every cost term it supports
//   calcActivationsFromSynergyDesignVariables.m,
//     findSynergyWeightsAndCommands.m, makeMtpActivatonSubset.m
//   calcMuscleJointMoments.m
//   calcGroupedActivationCost.m, calcGroupedNormalizedFiberLengthCost.m
//   nonlinearConstraints in computeNeuralControlOptimization.m
// operation by operation, so results match the MATLAB implementation to the
// last bit: the matrix products, the sums of squares and the summation order
// over muscles are the same, and the products and sums use the same BLAS
// routines MATLAB uses (dgemm, dgemv, ddot) when linked against MATLAB's
// BLAS (libmwblas). Only the BLAS prototypes (blas.h, ILP64 ptrdiff_t
// integers) are needed; any BLAS with that interface works outside MATLAB,
// but then the last bits of the products may differ.
//
// The muscle force-length and force-velocity curves only depend on the
// constant fiber lengths and velocities, so the caller passes their values
// (activeForceLengthCurve.m, forceVelocityCurve.m, passiveForceLengthCurve.m
// evaluated once) together with cos(pennationAngle).
//
// Array arguments are column-major (MATLAB order) with these sizes, where
// T trials, P points, N nodes, M muscles, S synergies, J joints:
//   bMatrix                         P x N
//   momentArms                      T x J x M x P
//   activeForce, forceVelocity,
//   passiveForce                    T x M x P
//   inverseDynamicsMoments          T x J x P
//   mtpActivations                  T x (muscles with MTP data) x P
//
// Evaluator is not thread safe (it keeps work buffers); use one per thread.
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

#ifndef NMSM_NCP_COST_H
#define NMSM_NCP_COST_H

#include <blas.h>
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdlib>
#include <initializer_list>
#include <new>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>
#if defined(_MSC_VER)
#include <malloc.h>
#endif

namespace ncp {

// 64-byte aligned storage, like MATLAB's own arrays, so the BLAS routines
// see the same alignment (and take the same code paths) as in MATLAB.
template <class T>
struct AlignedAllocator {
    using value_type = T;
    AlignedAllocator() = default;
    template <class U>
    AlignedAllocator(const AlignedAllocator<U>&) {}
    T* allocate(std::size_t n) {
        // at least one block, rounded up to whole blocks for aligned_alloc
        const std::size_t size = ((n * sizeof(T) + 63) / 64 + 1) * 64;
#if defined(_MSC_VER)
        void* pointer = _aligned_malloc(size, 64);
#else
        void* pointer = std::aligned_alloc(64, size);
#endif
        if (pointer == nullptr) throw std::bad_alloc();
        return static_cast<T*>(pointer);
    }
    void deallocate(T* pointer, std::size_t) {
#if defined(_MSC_VER)
        _aligned_free(pointer);
#else
        std::free(pointer);
#endif
    }
    template <class U>
    bool operator==(const AlignedAllocator<U>&) const { return true; }
    template <class U>
    bool operator!=(const AlignedAllocator<U>&) const { return false; }
};

using Buffer = std::vector<double, AlignedAllocator<double>>;
using Index = std::ptrdiff_t;

// Cost term types of calcNcpCost.m
enum CostType {
    MomentTracking = 1,
    ActivationTracking = 2,
    ActivationMinimization = 3, // also muscle_activation_minimization
    SynergyActivationMinimization = 4,
    GroupedActivations = 5,
    GroupedFiberLengths = 6
};

// An enabled cost term, in the order of params.costTerms.
struct CostTerm {
    int type = 0;
    double maxAllowableError = 1;
    double errorCenter = 0; // activation and synergy minimization only
};

// All constant problem data. Arrays the enabled cost terms do not use may be
// left empty.
struct Problem {
    Index numTrials = 0, numPoints = 0, numNodes = 0, numMuscles = 0,
        numSynergies = 0, numJoints = 0;
    // numSynergies and number of muscles of each synergy group
    std::vector<Index> groupNumSynergies, groupNumMuscles;
    // optimize_synergy_vectors false: the fixed weights that are prepended to
    // the design variables (inputs.fixedSynergyVectorFlat), else empty
    Buffer fixedSynergyVectorFlat;
    // enforce_bilateral_symmetry: inputs.numWeightsPerGroup(1), else 0
    Index bilateralNumWeights = 0;
    Buffer bMatrix;
    std::vector<CostTerm> costTerms;
    // moment_tracking
    Buffer momentArms, maxIsometricForce, cosPennationAngle, activeForce,
        forceVelocity, passiveForce, inverseDynamicsMoments;
    // inputs has mtpActivationsColumnNames: which activations have MTP data
    bool hasMtpColumns = false;
    std::vector<char> mtpMask; // numMuscles
    // inputs has mtpActivations
    bool hasMtpActivations = false;
    Buffer mtpActivations;
    // grouped_activations / grouped_fiber_lengths: 0-based muscle indices
    // of each group (empty groups are skipped like in MATLAB)
    std::vector<std::vector<Index>> activationGroups, fiberLengthGroups;
};

namespace detail {

inline void gemm(Index m, Index n, Index k, const double* a, const double* b,
        double* c) {
    const double one = 1.0, zero = 0.0;
    const char noTranspose = 'N';
    if (m == 0 || n == 0) return;
    if (k == 0) {
        for (Index i = 0; i < m * n; ++i) c[i] = 0.0;
        return;
    }
    if (n == 1) {
        // MATLAB uses a matrix-vector product for a single column
        const Index increment = 1;
        dgemv(&noTranspose, &m, &k, &one, a, &m, b, &increment, &zero, c,
            &increment);
        return;
    }
    dgemm(&noTranspose, &noTranspose, &m, &n, &k, &one, a, &m, b, &k, &zero,
        c, &m);
}

inline double dot(const Buffer& x, Index n) {
    if (n == 0) return 0.0;
    const Index increment = 1;
    return ddot(&n, x.data(), &increment, x.data(), &increment);
}

} // namespace detail

class Evaluator {
public:
    explicit Evaluator(Problem problem) : p(std::move(problem)) {
        validate();
        precompute();
    }

    const Problem& problem() const { return p; }

    // Number of design variables fmincon passes
    Index numDesignVariables() const {
        return numLongValues - (Index)p.fixedSynergyVectorFlat.size() -
            (p.fixedSynergyVectorFlat.empty() ? p.bilateralNumWeights : 0);
    }

    // computeNeuralControlCostFunction.m
    double cost(const double* values, Index numValues) {
        if (numValues != numDesignVariables()) {
            throw std::invalid_argument("Expected " +
                std::to_string(numDesignVariables()) +
                " design variables, got " + std::to_string(numValues));
        }
        const double* full = expand(values, numValues,
            !p.fixedSynergyVectorFlat.empty());
        findWeightsAndCommands(full);
        calcActivations();
        double total = 0;
        for (const CostTerm& term : p.costTerms) {
            const Index n = fillRawCost(term);
            const double root = std::sqrt((double)n);
            const double maxAllowableError = term.maxAllowableError;
            double* x = scaled.data();
            for (Index i = 0; i < n; ++i) {
                x[i] = (x[i] / maxAllowableError) / root;
            }
            total = total + detail::dot(scaled, n);
        }
        return total;
    }

    // Rows of the 'magnitude' normalization equality constraint
    Index numConstraintRows() const {
        return p.bilateralNumWeights > 0 ? p.groupNumSynergies[0] :
            p.numSynergies;
    }

    // nonlinearConstraints in computeNeuralControlOptimization.m: ceq of
    // the magnitude normalization (c is empty). target has numSynergies
    // values (only the first numConstraintRows are used).
    void magnitudeConstraint(const double* values, Index numValues,
            const double* target, Index numTarget, double* ceq) {
        const Index expected = numLongValues - p.bilateralNumWeights;
        if (numValues != expected) {
            throw std::invalid_argument("Expected " + std::to_string(expected)
                + " design variables, got " + std::to_string(numValues));
        }
        const Index rows = numConstraintRows();
        if (numTarget != p.numSynergies) {
            throw std::invalid_argument("The normalization target must have "
                "one value per synergy");
        }
        const double* full = expand(values, numValues, false);
        fillWeights(full);
        const Index S = p.numSynergies;
        for (Index r = 0; r < rows; ++r) {
            double sum = 0;
            for (Index m = 0; m < p.numMuscles; ++m) {
                const double w = weights[r + S * m];
                sum = sum + w * w;
            }
            ceq[r] = sum - target[r];
        }
    }

    // Results of the last cost evaluation (lastWeights also of the last
    // constraint evaluation)
    const Buffer& lastWeights() const { return weights; }       // S x M
    const Buffer& lastCommands() const { return commandsTPS; }  // T x P x S
    Buffer lastActivations() const { // T x M x P
        const Index T = p.numTrials, P = p.numPoints, M = p.numMuscles;
        Buffer output(T * M * P);
        for (Index q = 0; q < P; ++q) {
            for (Index m = 0; m < M; ++m) {
                for (Index t = 0; t < T; ++t) {
                    output[t + T * (m + M * q)] = activation(t, m, q);
                }
            }
        }
        return output;
    }

private:
    Problem p;
    Index numWeights = 0, numLongValues = 0;
    std::vector<Index> mtpIndices, nonMtpIndices;
    // moment_tracking: for each joint, the muscles with a nonzero moment
    // arm, and momentArms .* maxIsometricForce of these joints and muscles
    // in [joint][muscle of joint][point][trial] order; the muscle curves in
    // activations2d order
    std::vector<std::vector<Index>> jointMuscles;
    Buffer momentArmForce, activeForce2d, forceVelocity2d, passiveForce2d;
    bool needsMoments = false;
    // work buffers
    Buffer full, weights, commandNodes2d, commands2d, commandsTPS,
        activations2d, inner, jointSums, moments, scaled, groupMean;

    static Index product(std::initializer_list<Index> sizes) {
        Index output = 1;
        for (Index size : sizes) output *= size;
        return output;
    }

    void require(bool condition, const std::string& message) const {
        if (!condition) throw std::invalid_argument(message);
    }

    void validate() {
        const Index T = p.numTrials, P = p.numPoints, N = p.numNodes,
            M = p.numMuscles, S = p.numSynergies, J = p.numJoints;
        require(T > 0 && P > 0 && N > 0 && M > 0 && S > 0,
            "Problem sizes must be positive");
        require(p.groupNumSynergies.size() == p.groupNumMuscles.size() &&
            !p.groupNumSynergies.empty(), "Synergy group sizes are invalid");
        Index sumSynergies = 0, sumMuscles = 0;
        numWeights = 0;
        for (size_t g = 0; g < p.groupNumSynergies.size(); ++g) {
            require(p.groupNumSynergies[g] >= 0 && p.groupNumMuscles[g] >= 0,
                "Synergy group sizes are invalid");
            sumSynergies += p.groupNumSynergies[g];
            sumMuscles += p.groupNumMuscles[g];
            numWeights += p.groupNumSynergies[g] * p.groupNumMuscles[g];
        }
        require(sumSynergies == S && sumMuscles == M,
            "Synergy groups do not match numSynergies and numMuscles");
        numLongValues = numWeights + T * S * N;
        require(p.fixedSynergyVectorFlat.empty() ||
            (Index)p.fixedSynergyVectorFlat.size() == numWeights,
            "fixedSynergyVectorFlat must have one value per synergy weight");
        require(p.bilateralNumWeights >= 0 &&
            p.bilateralNumWeights <= numWeights,
            "Invalid bilateral symmetry weight count");
        require((Index)p.bMatrix.size() == P * N, "Bmatrix must be P x N");
        if (p.hasMtpColumns) {
            require((Index)p.mtpMask.size() == M,
                "The MTP muscle mask must have one value per muscle");
        }
        for (Index m = 0; m < M; ++m) {
            if (p.hasMtpColumns && p.mtpMask[m]) mtpIndices.push_back(m);
            else nonMtpIndices.push_back(m);
        }
        for (const CostTerm& term : p.costTerms) {
            switch (term.type) {
                case MomentTracking:
                    needsMoments = true;
                    require(J > 0, "moment_tracking needs moment arms");
                    require((Index)p.momentArms.size() == product({T, J, M, P})
                        && (Index)p.maxIsometricForce.size() == M
                        && (Index)p.cosPennationAngle.size() == M
                        && (Index)p.activeForce.size() == product({T, M, P})
                        && (Index)p.forceVelocity.size() == product({T, M, P})
                        && (Index)p.passiveForce.size() == product({T, M, P})
                        && (Index)p.inverseDynamicsMoments.size() ==
                            product({T, J, P}),
                        "moment_tracking data sizes do not match");
                    break;
                case ActivationTracking:
                    require(p.hasMtpColumns && p.hasMtpActivations,
                        "activation_tracking needs MTP activations");
                    require((Index)p.mtpActivations.size() ==
                        product({T, (Index)mtpIndices.size(), P}),
                        "mtpActivations size does not match");
                    break;
                case ActivationMinimization:
                case SynergyActivationMinimization:
                    break;
                case GroupedActivations:
                case GroupedFiberLengths: {
                    const auto& groups = term.type == GroupedActivations ?
                        p.activationGroups : p.fiberLengthGroups;
                    for (const auto& group : groups) {
                        for (Index index : group) {
                            require(index >= 0 && index < M,
                                "Muscle group index out of range");
                        }
                    }
                    break;
                }
                default:
                    throw std::invalid_argument("Unknown cost term type");
            }
        }
    }

    void precompute() {
        const Index T = p.numTrials, P = p.numPoints, N = p.numNodes,
            M = p.numMuscles, S = p.numSynergies, J = p.numJoints;
        full.resize(numLongValues);
        weights.assign(S * M, 0.0);
        commandNodes2d.resize(N * T * S);
        commands2d.resize(P * T * S);
        commandsTPS.resize(T * P * S);
        activations2d.resize(T * P * M);
        // largest raw cost vector of any term
        Index maxRaw = T * P * S;
        maxRaw = std::max(maxRaw, T * M * P);
        for (const CostTerm& term : p.costTerms) {
            if (term.type == MomentTracking) {
                maxRaw = std::max(maxRaw, T * J * P);
            } else if (term.type == GroupedActivations ||
                    term.type == GroupedFiberLengths) {
                const auto& groups = term.type == GroupedActivations ?
                    p.activationGroups : p.fiberLengthGroups;
                Index count = 0;
                for (const auto& group : groups) {
                    count += T * (Index)group.size() * P;
                }
                maxRaw = std::max(maxRaw, count);
            }
        }
        scaled.resize(maxRaw);
        groupMean.resize(T * P);
        if (!needsMoments) return;
        // Everything per muscle is stored like activations2d, (T * P) x M
        const Index TP = T * P;
        inner.resize(TP * M);
        jointSums.resize(TP);
        moments.resize(T * J * P);
        activeForce2d.resize(TP * M);
        forceVelocity2d.resize(TP * M);
        passiveForce2d.resize(TP * M);
        for (Index m = 0; m < M; ++m) {
            for (Index q = 0; q < P; ++q) {
                for (Index t = 0; t < T; ++t) {
                    const Index from = t + T * (m + M * q);
                    const Index to = (t + T * q) + TP * m;
                    activeForce2d[to] = p.activeForce[from];
                    forceVelocity2d[to] = p.forceVelocity[from];
                    passiveForce2d[to] = p.passiveForce[from];
                }
            }
        }
        jointMuscles.assign(J, {});
        momentArmForce.clear();
        for (Index j = 0; j < J; ++j) {
            for (Index m = 0; m < M; ++m) {
                bool nonzero = false;
                for (Index q = 0; q < P && !nonzero; ++q) {
                    for (Index t = 0; t < T; ++t) {
                        if (p.momentArms[t + T * (j + J * (m + M * q))] != 0) {
                            nonzero = true;
                            break;
                        }
                    }
                }
                if (!nonzero) continue;
                jointMuscles[j].push_back(m);
                for (Index q = 0; q < P; ++q) {
                    for (Index t = 0; t < T; ++t) {
                        momentArmForce.push_back(
                            p.momentArms[t + T * (j + J * (m + M * q))] *
                            p.maxIsometricForce[m]);
                    }
                }
            }
        }
    }

    // computeNeuralControlCostFunction.m / nonlinearConstraints: prepend the
    // fixed weights or repeat the first group's weights
    const double* expand(const double* values, Index numValues,
            bool prependFixed) {
        Index position = 0;
        if (prependFixed) {
            for (double value : p.fixedSynergyVectorFlat) full[position++] = value;
        } else if (p.bilateralNumWeights > 0) {
            for (Index i = 0; i < p.bilateralNumWeights; ++i) {
                full[position++] = values[i];
            }
        }
        for (Index i = 0; i < numValues; ++i) full[position++] = values[i];
        return full.data();
    }

    // First part of findSynergyWeightsAndCommands.m
    void fillWeights(const double* values) {
        const Index S = p.numSynergies;
        std::fill(weights.begin(), weights.end(), 0.0);
        Index valuesIndex = 0, row = 0, column = 0;
        for (size_t g = 0; g < p.groupNumSynergies.size(); ++g) {
            const Index numMuscles = p.groupNumMuscles[g];
            for (Index j = 0; j < p.groupNumSynergies[g]; ++j) {
                for (Index k = 0; k < numMuscles; ++k) {
                    weights[row + S * (column + k)] = values[valuesIndex + k];
                }
                valuesIndex += numMuscles;
                ++row;
            }
            column += numMuscles;
        }
    }

    // findSynergyWeightsAndCommands.m: commands = permute(reshape(
    // Bmatrix * commandNodes2d, P, T, S), [2 1 3]), stored T x P x S
    void findWeightsAndCommands(const double* values) {
        const Index T = p.numTrials, P = p.numPoints, N = p.numNodes,
            S = p.numSynergies;
        fillWeights(values);
        // commandNodes2d column t + T * s holds the nodes of trial t and
        // synergy s, which the values list trial by trial
        for (Index t = 0; t < T; ++t) {
            for (Index s = 0; s < S; ++s) {
                const double* source = values + numWeights + (t * S + s) * N;
                double* target = commandNodes2d.data() + (t + T * s) * N;
                for (Index n = 0; n < N; ++n) target[n] = source[n];
            }
        }
        detail::gemm(P, T * S, N, p.bMatrix.data(), commandNodes2d.data(),
            commands2d.data());
        if (T == 1) {
            std::copy(commands2d.begin(), commands2d.end(),
                commandsTPS.begin());
        } else {
            for (Index s = 0; s < S; ++s) {
                for (Index t = 0; t < T; ++t) {
                    for (Index q = 0; q < P; ++q) {
                        commandsTPS[t + T * (q + P * s)] =
                            commands2d[q + P * (t + T * s)];
                    }
                }
            }
        }
    }

    // calcActivationsFromSynergyDesignVariables.m: activations2d is the
    // (T * P) x M product, the activations are permute(reshape(
    // activations2d, T, P, M), [1 3 2]), read in place with activation()
    void calcActivations() {
        const Index T = p.numTrials, P = p.numPoints, M = p.numMuscles,
            S = p.numSynergies;
        // reshape(commands, [], S) is commandsTPS as a (T * P) x S matrix
        detail::gemm(T * P, M, S, commandsTPS.data(), weights.data(),
            activations2d.data());
    }

    // activations(t, m, q) (0-based)
    double activation(Index t, Index m, Index q) const {
        return activations2d[(t + p.numTrials * q) +
            p.numTrials * p.numPoints * m];
    }

    // calcMuscleJointMoments.m, summed over muscles in muscle order
    void calcMuscleJointMoments() {
        const Index T = p.numTrials, P = p.numPoints, M = p.numMuscles,
            J = p.numJoints, TP = T * P;
        // activation .* activeForce .* forceVelocity + passiveForce, in
        // activations2d order. check becomes NaN if any value is not finite.
        double* in = inner.data();
        const double* act = activations2d.data();
        const double* active = activeForce2d.data();
        const double* velocity = forceVelocity2d.data();
        const double* passive = passiveForce2d.data();
        for (Index i = 0; i < TP * M; ++i) {
            in[i] = act[i] * active[i] * velocity[i] + passive[i];
        }
        double check = 0;
        for (Index i = 0; i < TP * M; ++i) check = check + in[i] * 0.0;
        if (check != 0) {
            // NaN or Inf: also zero moment arms give NaN, as in MATLAB
            for (Index q = 0; q < P; ++q) {
                for (Index j = 0; j < J; ++j) {
                    for (Index t = 0; t < T; ++t) {
                        double sum = 0;
                        for (Index m = 0; m < M; ++m) {
                            sum = sum + p.momentArms[t + T * (j + J *
                                (m + M * q))] * p.maxIsometricForce[m] *
                                inner[(t + T * q) + TP * m] *
                                p.cosPennationAngle[m];
                        }
                        moments[t + T * (j + J * q)] = sum;
                    }
                }
            }
            return;
        }
        // Muscles without a moment arm about a joint only add zeros, so
        // they are skipped. Each (trial, point) sum still adds the muscles
        // one at a time in muscle order, like sum(..., 3).
        const double* force = momentArmForce.data();
        double* sums = jointSums.data();
        double* output = moments.data();
        for (Index j = 0; j < J; ++j) {
            for (Index i = 0; i < TP; ++i) sums[i] = 0.0;
            for (Index m : jointMuscles[j]) {
                const double cosine = p.cosPennationAngle[m];
                const double* muscleInner = in + TP * m;
                for (Index i = 0; i < TP; ++i) {
                    sums[i] = sums[i] + force[i] * muscleInner[i] * cosine;
                }
                force += TP;
            }
            for (Index q = 0; q < P; ++q) {
                for (Index t = 0; t < T; ++t) {
                    output[t + T * (j + J * q)] = sums[t + T * q];
                }
            }
        }
    }

    // groupActivations - mean(groupActivations, 2) for each nonempty group,
    // in reshape(..., 1, []) order, appended to scaled from position n
    Index appendGroupedDeviations(
            const std::vector<std::vector<Index>>& groups, Index n) {
        const Index T = p.numTrials, P = p.numPoints, TP = T * P;
        const double* act = activations2d.data();
        double* mean = groupMean.data();
        double* out = scaled.data();
        for (const auto& group : groups) {
            if (group.empty()) continue;
            const Index size = (Index)group.size();
            const Index* members = group.data();
            for (Index i = 0; i < TP; ++i) {
                double sum = 0;
                for (Index k = 0; k < size; ++k) {
                    sum = sum + act[i + TP * members[k]];
                }
                mean[i] = sum / (double)size;
            }
            for (Index q = 0; q < P; ++q) {
                for (Index k = 0; k < size; ++k) {
                    const double* column = act + TP * members[k] + T * q;
                    for (Index t = 0; t < T; ++t) {
                        out[n++] = column[t] - mean[t + T * q];
                    }
                }
            }
        }
        return n;
    }

    // Writes rawCost(:) of one term of calcNcpCost.m to scaled and returns
    // its length
    Index fillRawCost(const CostTerm& term) {
        const Index T = p.numTrials, P = p.numPoints, J = p.numJoints,
            S = p.numSynergies, TP = T * P;
        const double* act = activations2d.data();
        double* out = scaled.data();
        Index n = 0;
        switch (term.type) {
            case MomentTracking: {
                calcMuscleJointMoments();
                const double* modeled = moments.data();
                const double* experimental = p.inverseDynamicsMoments.data();
                for (Index i = 0; i < T * J * P; ++i) {
                    out[i] = modeled[i] - experimental[i];
                }
                n = T * J * P;
                break;
            }
            case ActivationTracking: {
                // activations(:, mtp, :) - mtpActivations
                const Index count = (Index)mtpIndices.size();
                const Index* muscles = mtpIndices.data();
                const double* tracked = p.mtpActivations.data();
                for (Index q = 0; q < P; ++q) {
                    for (Index k = 0; k < count; ++k) {
                        const double* column = act + TP * muscles[k] + T * q;
                        for (Index t = 0; t < T; ++t) {
                            out[n] = column[t] - tracked[n];
                            ++n;
                        }
                    }
                }
                break;
            }
            case ActivationMinimization: {
                // reshape(activations(:, ~mtp, :), [], 1) - errorCenter
                const Index count = (Index)nonMtpIndices.size();
                const Index* muscles = nonMtpIndices.data();
                const double center = term.errorCenter;
                for (Index q = 0; q < P; ++q) {
                    for (Index k = 0; k < count; ++k) {
                        const double* column = act + TP * muscles[k] + T * q;
                        for (Index t = 0; t < T; ++t) {
                            out[n++] = column[t] - center;
                        }
                    }
                }
                break;
            }
            case SynergyActivationMinimization: {
                const double* commands = commandsTPS.data();
                const double center = term.errorCenter;
                for (Index i = 0; i < T * P * S; ++i) {
                    out[i] = commands[i] - center;
                }
                n = T * P * S;
                break;
            }
            case GroupedActivations:
                n = appendGroupedDeviations(p.activationGroups, 0);
                break;
            case GroupedFiberLengths:
                // calcGroupedNormalizedFiberLengthCost.m groups activations
                n = appendGroupedDeviations(p.fiberLengthGroups, 0);
                break;
        }
        return n;
    }
};

} // namespace ncp

#endif
