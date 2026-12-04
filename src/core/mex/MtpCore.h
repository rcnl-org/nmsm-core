// This file is part of the NMSM Pipeline, see file for full license.
//
// Plain C++ (no MATLAB API) implementation of the Muscle Tendon
// Personalization (MTP) fmincon objective and nonlinear constraint:
//   computeMuscleTendonCostFunction.m   -> mtp::calcCost
//   calcMuscleTendonNonLinearConstraints.m -> mtp::calcConstraints
// including makeMtpValuesAsStruct, calcMtpModeledValues,
// calcMtpSynXModeledValues (calcMuscleExcitationsSynX with MATLAB's
// not-a-knot spline()), the muscle model curves and every cost term of
// calcMtpCost.m. The operations follow the MATLAB code element by element
// and in the same order so the results agree to rounding.
//
// The Problem holds views (pointers) into the caller's arrays, so building
// one is cheap and nothing is copied. Arrays are column-major with MATLAB's
// dimension order, e.g. muscleTendonLength is trials x muscles x frames.
//
// Anything the MATLAB code would treat differently from what is
// implemented here (unknown cost terms, sizes that MATLAB would broadcast
// or reject, NMF synergies, ...) throws mtp::Unsupported, and the caller
// then uses the MATLAB implementation, which gives the MATLAB result or
// error.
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

#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <limits>
#include <stdexcept>
#include <string>
#include <vector>

namespace mtp {

// The MATLAB implementation must be used for this problem or evaluation.
class Unsupported : public std::runtime_error {
public:
    using std::runtime_error::runtime_error;
};

// Row vector view (1 x size).
struct Vector {
    const double* data = nullptr;
    std::size_t size = 0;
    double operator[](std::size_t i) const { return data[i]; }
};

// Column-major matrix view.
struct Matrix {
    const double* data = nullptr;
    int rows = 0;
    int cols = 0;
};

// MATLAB pp-form spline with scalar values (pp.dim == 1): breaks has
// pieces + 1 entries, coefs is pieces x order, column-major.
struct Spline {
    const double* breaks = nullptr;
    const double* coefs = nullptr;
    int pieces = 0;
    int order = 0;
};

enum class CostType {
    MomentTrackingSynX,                       // inverse_dynamics_load_tracking_SynX
    MomentTracking,                           // inverse_dynamics_load_tracking
    ActivationTimeConstantDeviation,          // activation_time_constant_deviation
    ActivationNonlinearityDeviation,          // activation_nonlinearity_deviation
    OptimalFiberLengthDeviation,              // optimal_fiber_length_deviation
    TendonSlackLengthDeviation,               // tendon_slack_length_deviation
    EmgScaleFactorDeviation,                  // emg_scale_factor_deviation
    ElectromechanicalDelayDeviation,          // electromechanical_delay_deviation
    NormalizedFiberLengthDeviation,           // normalized_fiber_length_deviation
    MinimumNormalizedFiberLengthDeviation,    // minimum_normalized_fiber_length_deviation
    MaximumNormalizedFiberLengthDeviation,    // maximum_normalized_fiber_length_deviation
    PassiveForceMinimization,                 // passive_force_minimization
    MuscleExcitationMinimization,             // muscle_excitation_minimization
    GroupedNormalizedFiberLengthSimilarity,   // grouped_normalized_fiber_length_similarity
    GroupedEmgScaleFactorSimilarity,          // grouped_emg_scale_factor_similarity
    GroupedElectromechanicalDelaySimilarity,  // grouped_electromechanical_delay_similarity
    GroupedActivationTimeConstantSimilarity,  // grouped_activation_time_constant_similarity
    GroupedActivationNonlinearitySimilarity,  // grouped_activation_nonlinearity_similarity
    GroupedActivationSimilarity,              // grouped_activation_similarity
    ExtrapolatedMuscleActivationMinimization, // extrapolated_muscle_activation_minimization
    ResidualMuscleActivationMinimization      // residual_muscle_activation_minimization
};

// Returns false if the name is not an MTP cost term type.
inline bool costTypeFromName(const std::string& name, CostType& type)
{
    static const struct { const char* name; CostType type; } table[] = {
        {"inverse_dynamics_load_tracking_SynX", CostType::MomentTrackingSynX},
        {"inverse_dynamics_load_tracking", CostType::MomentTracking},
        {"activation_time_constant_deviation",
            CostType::ActivationTimeConstantDeviation},
        {"activation_nonlinearity_deviation",
            CostType::ActivationNonlinearityDeviation},
        {"optimal_fiber_length_deviation",
            CostType::OptimalFiberLengthDeviation},
        {"tendon_slack_length_deviation",
            CostType::TendonSlackLengthDeviation},
        {"emg_scale_factor_deviation", CostType::EmgScaleFactorDeviation},
        {"electromechanical_delay_deviation",
            CostType::ElectromechanicalDelayDeviation},
        {"normalized_fiber_length_deviation",
            CostType::NormalizedFiberLengthDeviation},
        {"minimum_normalized_fiber_length_deviation",
            CostType::MinimumNormalizedFiberLengthDeviation},
        {"maximum_normalized_fiber_length_deviation",
            CostType::MaximumNormalizedFiberLengthDeviation},
        {"passive_force_minimization", CostType::PassiveForceMinimization},
        {"muscle_excitation_minimization",
            CostType::MuscleExcitationMinimization},
        {"grouped_normalized_fiber_length_similarity",
            CostType::GroupedNormalizedFiberLengthSimilarity},
        {"grouped_emg_scale_factor_similarity",
            CostType::GroupedEmgScaleFactorSimilarity},
        {"grouped_electromechanical_delay_similarity",
            CostType::GroupedElectromechanicalDelaySimilarity},
        {"grouped_activation_time_constant_similarity",
            CostType::GroupedActivationTimeConstantSimilarity},
        {"grouped_activation_nonlinearity_similarity",
            CostType::GroupedActivationNonlinearitySimilarity},
        {"grouped_activation_similarity",
            CostType::GroupedActivationSimilarity},
        {"extrapolated_muscle_activation_minimization",
            CostType::ExtrapolatedMuscleActivationMinimization},
        {"residual_muscle_activation_minimization",
            CostType::ResidualMuscleActivationMinimization},
    };
    for (const auto& entry : table) {
        if (name == entry.name) {
            type = entry.type;
            return true;
        }
    }
    return false;
}

// An enabled cost term. Optional fields follow valueOrAlternate and
// getErrorCenterOrInitialGuess.
struct CostTerm {
    CostType type = CostType::MomentTracking;
    bool hasMaxAllowableError = false;
    double maxAllowableError = 0;
    bool hasErrorCenter = false;      // the errorCenter field exists
    double errorCenter = 0;
    int hasErrorCenterFlag = -1;      // hasErrorCenter field, -1 if absent

    double maxError(double alternative) const
    {
        return hasMaxAllowableError ? maxAllowableError : alternative;
    }
    double errorCenterOr(double alternative) const
    {
        return hasErrorCenter ? errorCenter : alternative;
    }
    // getErrorCenterOrInitialGuess: true if the error center is the target
    bool usesErrorCenter() const
    {
        if (hasErrorCenterFlag >= 0) return hasErrorCenterFlag == 1;
        return hasErrorCenter && !std::isnan(errorCenter);
    }
};

// Cell array of muscle index row vectors, 1-based as in MATLAB.
using Groups = std::vector<std::vector<int>>;

struct SynergyExtrapolationData {
    int numberOfSynergies = 0;
    Groups missingEmgChannelGroups;
    Groups currentEmgChannelGroups;
    Groups synergyCategorizationOfTrials;
    Groups residualCategorizationOfTrials;
    std::vector<Matrix> extrapolationCommands;
    std::vector<Matrix> residualCommands;
    const double* emgDataExpanded = nullptr; // trials x muscles x emg frames
    int emgDataFrames = 0;                   // size(inputs.emgData, 3)
    int numberOfExtrapolationWeights = 0;
};

struct Problem {
    int numTrials = 0;
    int numMuscles = 0;
    int numCoordinates = 0;
    int numEmgFrames = 0;       // padded EMG frames
    int numFrames = 0;          // data frames
    int numPaddingFrames = 0;

    const double* emgTime = nullptr;          // trials x emg frames
    std::vector<Spline> emgSplines;           // trials x muscles
    const double* muscleTendonLength = nullptr;   // trials x muscles x frames
    const double* muscleTendonVelocity = nullptr; // trials x muscles x frames
    const double* momentArms = nullptr;  // trials x coordinates x muscles x frames
    const double* inverseDynamicsMoments = nullptr;   // trials x coords x frames
    const double* normalizedFiberLength = nullptr;    // initial, t x m x f
    Vector optimalFiberLength;
    Vector tendonSlackLength;
    Vector pennationAngle;
    Vector maxIsometricForce;
    Vector vMaxFactor;          // scalar or one per muscle

    std::vector<Vector> primaryValues;
    std::vector<double> isIncluded;
    Vector electromechanicalDelays;   // inputs.electromechanicalDelays

    bool hasActivationGroups = false;
    Groups activationGroups;
    bool hasNormalizedFiberLengthGroups = false;
    Groups normalizedFiberLengthGroups;
    bool hasEmgParameterGroups = false;
    Groups emgParameterGroups;

    std::vector<CostTerm> costTerms;  // enabled terms, in order
    bool hasMaxNormalizedMuscleFiberLength = false;
    double maxNormalizedMuscleFiberLength = 0;
    bool hasMinNormalizedMuscleFiberLength = false;
    double minNormalizedMuscleFiberLength = 0;

    bool hasSynergyExtrapolation = false;
    SynergyExtrapolationData synergyExtrapolation;
};

struct Values {
    std::vector<double> electromechanicalDelays;
    std::vector<double> activationTimeConstants;
    std::vector<double> activationNonlinearityConstants;
    std::vector<double> emgScaleFactors;
    std::vector<double> optimalFiberLengthScaleFactors;
    std::vector<double> tendonSlackLengthScaleFactors;
    std::vector<double> synergyWeights;
};

struct ModeledValues {
    std::vector<double> muscleExcitations;         // t x m x emg frames
    std::vector<double> muscleExcitationsNoTDelay; // SynX only
    std::vector<double> muscleActivations;         // t x m x f
    std::vector<double> normalizedFiberLength;     // t x m x f
    std::vector<double> normalizedFiberVelocity;   // t x m x f
    std::vector<double> passiveForce;              // t x m x f
    std::vector<double> muscleJointMoments;        // t x c x f
};

namespace detail {

inline double meanOf(const std::vector<double>& v)
{
    double sum = 0;
    for (double x : v) sum += x;
    return sum / static_cast<double>(v.size());
}

// calcDeviationCostTerm with a scalar error center and allowable error
inline double deviationCost(const double* value, std::size_t n,
    double errorCenter, double maxAllowableError)
{
    const double count = static_cast<double>(n);
    double sum = 0;
    for (std::size_t i = 0; i < n; ++i) {
        const double scaled = (value[i] - errorCenter) / maxAllowableError;
        double cost = scaled * scaled / count;
        if (std::isnan(cost)) cost = 0;
        sum += cost;
    }
    return sum;
}

inline double deviationCost(const std::vector<double>& value,
    double errorCenter, double maxAllowableError)
{
    return deviationCost(value.data(), value.size(), errorCenter,
        maxAllowableError);
}

// a - b for row vectors with MATLAB implicit expansion
inline std::vector<double> subtract(const std::vector<double>& a,
    const std::vector<double>& b)
{
    if (a.size() == b.size()) {
        std::vector<double> out(a.size());
        for (std::size_t i = 0; i < a.size(); ++i) out[i] = a[i] - b[i];
        return out;
    }
    if (b.size() == 1) {
        std::vector<double> out(a.size());
        for (std::size_t i = 0; i < a.size(); ++i) out[i] = a[i] - b[0];
        return out;
    }
    if (a.size() == 1) {
        std::vector<double> out(b.size());
        for (std::size_t i = 0; i < b.size(); ++i) out[i] = a[0] - b[i];
        return out;
    }
    throw Unsupported("deviation sizes do not match");
}

inline std::vector<double> toVector(const Vector& v)
{
    return std::vector<double>(v.data, v.data + v.size);
}

// lowestIndex = min(cell2mat(groups)) - 1
inline int lowestIndex(const Groups& groups)
{
    int lowest = std::numeric_limits<int>::max();
    for (const auto& group : groups)
        for (int index : group) lowest = std::min(lowest, index);
    return lowest - 1;
}

inline int totalGroupSize(const Groups& groups)
{
    int total = 0;
    for (const auto& group : groups) total += static_cast<int>(group.size());
    return total;
}

// calcDifferencesInEmgGroups: each group's values minus the group mean
inline std::vector<double> differencesInGroups(
    const std::vector<double>& values, const Groups& groups)
{
    std::vector<double> out;
    if (groups.empty()) return out;
    const int lowest = lowestIndex(groups);
    for (const auto& group : groups) {
        std::vector<double> selected;
        for (int index : group) {
            const int i = index - lowest - 1;
            if (i < 0 || i >= static_cast<int>(values.size()))
                throw Unsupported("group index out of range");
            selected.push_back(values[i]);
        }
        const double mean = meanOf(selected);
        for (double x : selected) out.push_back(x - mean);
    }
    return out;
}

// pp-form evaluation exactly as ppval.m for scalar-valued splines
inline double ppval(const double* breaks, const double* coefs, int pieces,
    int order, double x)
{
    int piece;
    if (std::isnan(x)) {
        piece = 0;
    } else if (x == std::numeric_limits<double>::infinity()) {
        piece = pieces - 1;
    } else {
        // histc(x, [-inf, breaks(2:l), inf])
        piece = static_cast<int>(std::upper_bound(breaks + 1,
            breaks + pieces, x) - (breaks + 1));
    }
    const double local = x - breaks[piece];
    double v = coefs[piece];
    for (int i = 1; i < order; ++i)
        v = local * v + coefs[piece + static_cast<std::size_t>(i) * pieces];
    return v;
}

// spline(x, y) (not-a-knot) for scalar-valued y, as spline.m, chckxy.m,
// pwch.m and mkpp.m compute it. Returns breaks and pieces x order coefs.
inline void makeSpline(std::vector<double> x, std::vector<double> y,
    std::vector<double>& breaks, std::vector<double>& coefs, int& pieces,
    int& order)
{
    // chckxy: drop NaN sites and NaN values
    {
        std::vector<double> xs, ys;
        for (std::size_t i = 0; i < x.size(); ++i) {
            if (std::isnan(x[i])) continue;
            xs.push_back(x[i]);
            ys.push_back(y[i]);
        }
        for (std::size_t i = 1; i < xs.size(); ++i)
            if (!(xs[i] > xs[i - 1]))
                throw Unsupported("spline sites are not increasing");
        x.clear();
        y.clear();
        for (std::size_t i = 0; i < xs.size(); ++i) {
            if (std::isnan(ys[i])) continue;
            x.push_back(xs[i]);
            y.push_back(ys[i]);
        }
    }
    const int n = static_cast<int>(x.size());
    if (n < 2) throw Unsupported("spline needs at least two points");
    std::vector<double> dx(n - 1), divdif(n - 1);
    for (int i = 0; i < n - 1; ++i) {
        dx[i] = x[i + 1] - x[i];
        divdif[i] = (y[i + 1] - y[i]) / dx[i];
    }
    if (n == 2) {
        breaks = x;
        pieces = 1;
        order = 2;
        coefs = {divdif[0], y[0]};
        return;
    }
    if (n == 3) {
        const double c3 = (divdif[1] - divdif[0]) / (x[2] - x[0]);
        const double c2 = divdif[0] - c3 * dx[0];
        breaks = {x[0], x[2]};
        pieces = 1;
        order = 3;
        coefs = {c3, c2, y[0]};
        return;
    }
    // Right-hand side b and the slopes s from s = b / c, where c is the
    // sparse tridiagonal matrix from spdiags. b / c = (c' \ b')', which
    // MATLAB solves with the LAPACK tridiagonal solver (dgtsv).
    std::vector<double> b(n);
    for (int k = 1; k < n - 1; ++k)
        b[k] = 3 * (dx[k] * divdif[k - 1] + dx[k - 1] * divdif[k]);
    const double x31 = x[2] - x[0];
    const double xn = x[n - 1] - x[n - 3];
    b[0] = ((dx[0] + 2 * x31) * dx[1] * divdif[0]
        + dx[0] * dx[0] * divdif[1]) / x31;
    b[n - 1] = (dx[n - 2] * dx[n - 2] * divdif[n - 3]
        + (2 * xn + dx[n - 2]) * dx[n - 3] * divdif[n - 2]) / xn;
    // c': subdiagonal dl(j) = c(j, j+1), diagonal d(j) = c(j, j),
    // superdiagonal du(j) = c(j+1, j) (0-based j)
    std::vector<double> dl(n - 1), d(n), du(n - 1);
    for (int j = 0; j < n - 2; ++j) dl[j] = dx[j + 1];
    dl[n - 2] = xn;
    d[0] = dx[1];
    for (int j = 1; j < n - 1; ++j) d[j] = 2 * (dx[j] + dx[j - 1]);
    d[n - 1] = dx[n - 3];
    du[0] = x31;
    for (int j = 1; j < n - 1; ++j) du[j] = dx[j - 1];
    // dgtsv with one right-hand side (reference LAPACK)
    for (int i = 0; i < n - 2; ++i) {
        if (std::fabs(d[i]) >= std::fabs(dl[i])) {
            if (d[i] == 0) throw Unsupported("singular spline system");
            const double fact = dl[i] / d[i];
            d[i + 1] = d[i + 1] - fact * du[i];
            b[i + 1] = b[i + 1] - fact * b[i];
            dl[i] = 0;
        } else {
            const double fact = d[i] / dl[i];
            d[i] = dl[i];
            double temp = d[i + 1];
            d[i + 1] = du[i] - fact * temp;
            dl[i] = du[i + 1];
            du[i + 1] = -fact * dl[i];
            du[i] = temp;
            temp = b[i];
            b[i] = b[i + 1];
            b[i + 1] = temp - fact * b[i + 1];
        }
    }
    {
        const int i = n - 2;
        if (std::fabs(d[i]) >= std::fabs(dl[i])) {
            if (d[i] == 0) throw Unsupported("singular spline system");
            const double fact = dl[i] / d[i];
            d[i + 1] = d[i + 1] - fact * du[i];
            b[i + 1] = b[i + 1] - fact * b[i];
        } else {
            const double fact = d[i] / dl[i];
            d[i] = dl[i];
            double temp = d[i + 1];
            d[i + 1] = du[i] - fact * temp;
            du[i] = temp;
            temp = b[i];
            b[i] = b[i + 1];
            b[i + 1] = temp - fact * b[i + 1];
        }
    }
    if (d[n - 1] == 0) throw Unsupported("singular spline system");
    b[n - 1] = b[n - 1] / d[n - 1];
    b[n - 2] = (b[n - 2] - du[n - 2] * b[n - 1]) / d[n - 2];
    for (int i = n - 3; i >= 0; --i)
        b[i] = (b[i] - du[i] * b[i + 1] - dl[i] * b[i + 2]) / d[i];
    const std::vector<double>& s = b;
    // pwch
    pieces = n - 1;
    order = 4;
    breaks = x;
    coefs.assign(static_cast<std::size_t>(pieces) * 4, 0.0);
    for (int i = 0; i < pieces; ++i) {
        const double dzzdx = (divdif[i] - s[i]) / dx[i];
        const double dzdxdx = (s[i + 1] - divdif[i]) / dx[i];
        coefs[i] = (dzdxdx - dzzdx) / dx[i];
        coefs[i + pieces] = 2 * dzzdx - dzdxdx;
        coefs[i + 2 * pieces] = s[i];
        coefs[i + 3 * pieces] = y[i];
    }
}

inline std::size_t idx3(int a, int b, int c, int na, int nb)
{
    return static_cast<std::size_t>(a)
        + static_cast<std::size_t>(na) * (b + static_cast<std::size_t>(nb) * c);
}

// interpTime of calcEmgDataWith*TimeDelay for one trial
inline std::vector<double> interpolationTimes(const Problem& p, int trial)
{
    const int n = p.numEmgFrames;
    const double first = p.emgTime[trial];
    const double last = p.emgTime[trial
        + static_cast<std::size_t>(p.numTrials) * (n - 1)];
    std::vector<double> out(n);
    const double n1 = static_cast<double>(n - 1);
    for (int f = 0; f < n; ++f) {
        // linspace(0, 1, n)
        const double fraction = (f == n - 1) ? 1.0 : static_cast<double>(f) / n1;
        out[f] = (last - first) * fraction + first;
    }
    return out;
}

// calcEmgDataWithCommonTimeDelay / calcEmgDataWithMuscleSpecificTimeDelay
// for splines given as trials x muscles; delays are already divided by 10.
template <typename SplineAt>
inline void evaluateDelayedSplines(const Problem& p,
    const std::vector<double>& timeDelay, SplineAt splineAt,
    std::vector<double>& emg)
{
    const int nt = p.numTrials, nm = p.numMuscles, nf = p.numEmgFrames;
    emg.assign(static_cast<std::size_t>(nt) * nm * nf, 0.0);
    const bool common = timeDelay.size() == 1;
    for (int t = 0; t < nt; ++t) {
        const std::vector<double> interpTime = interpolationTimes(p, t);
        for (int m = 0; m < nm; ++m) {
            const double delay = common ? timeDelay[0] : timeDelay[m];
            const Spline s = splineAt(t, m);
            for (int f = 0; f < nf; ++f)
                emg[idx3(t, m, f, nt, nm)] = ppval(s.breaks, s.coefs,
                    s.pieces, s.order, interpTime[f] - delay);
        }
    }
}

// calcNeuralActivations followed by calcMuscleActivations
inline void calcActivations(const Problem& p, const Values& v,
    const std::vector<double>& excitations, std::vector<double>& activations)
{
    const int nt = p.numTrials, nm = p.numMuscles, nfe = p.numEmgFrames;
    std::vector<double> inverseDeactivation(nm), difference(nm);
    for (int m = 0; m < nm; ++m) {
        const double activation = v.activationTimeConstants[m] / 100;
        const double deactivation = 4 * activation;
        inverseDeactivation[m] = 1 / deactivation;
        difference[m] = (1 / activation) - inverseDeactivation[m];
    }
    std::vector<double> interval(nt);
    for (int t = 0; t < nt; ++t) {
        double sum = 0;
        for (int f = 0; f < nfe - 1; ++f)
            sum += p.emgTime[t + static_cast<std::size_t>(nt) * (f + 1)]
                - p.emgTime[t + static_cast<std::size_t>(nt) * f];
        interval[t] = sum / static_cast<double>(nfe - 1);
    }
    std::vector<double> neural(static_cast<std::size_t>(nt) * nm * nfe, 0.0);
    for (int j = 2; j < nfe; ++j) {
        for (int m = 0; m < nm; ++m) {
            for (int t = 0; t < nt; ++t) {
                const double e = excitations[idx3(t, m, j, nt, nm)];
                const double timeConstants = 2 * interval[t]
                    * (difference[m] * e + inverseDeactivation[m]);
                const double denominator = timeConstants + 3;
                const double numerator = timeConstants * e
                    + 4 * neural[idx3(t, m, j - 1, nt, nm)]
                    - neural[idx3(t, m, j - 2, nt, nm)];
                neural[idx3(t, m, j, nt, nm)] = numerator / denominator;
            }
        }
    }
    // see Meyer 2017 equation 8
    const double g1 = 29.280183270562596, g2 = 4.107869238218326,
        g3 = 1.000004740962477, g4 = -7.623282868703527,
        g5 = 17.227022969058535, g6 = 0.884220539986325;
    const int nf = p.numFrames;
    activations.assign(static_cast<std::size_t>(nt) * nm * nf, 0.0);
    for (int f = 0; f < nf; ++f) {
        for (int m = 0; m < nm; ++m) {
            const double a = v.activationNonlinearityConstants[m];
            for (int t = 0; t < nt; ++t) {
                double n = neural[idx3(t, m, f + p.numPaddingFrames, nt, nm)];
                if (n < 0) n = 0;
                const double denominator = g1 * std::pow(n + g6, g5) + g2;
                const double bracketed = (g4 / denominator) + g3;
                activations[idx3(t, m, f, nt, nm)] =
                    (1 - a) * n + a * bracketed;
            }
        }
    }
}

inline double activeForceLengthCurve(double l)
{
    const double b11 = 0.8174335195120225, b21 = 1.054348561163096,
        b31 = 0.16194288662761705, b41 = 0.06381565266097716,
        b12 = 0.43130780147182907, b22 = 0.7163004817144202,
        b32 = -0.029060905806803296, b42 = 0.19835014521987723,
        b13 = 0.1, b23 = 1.0, b33 = 0.353553390593274, b43 = 0.0;
    const double a1 = l - b21, d1 = b31 + b41 * l;
    const double a2 = l - b22, d2 = b32 + b42 * l;
    const double a3 = l - b23, d3 = b33 + b43 * l;
    return b11 * std::exp(-0.5 * (a1 * a1) / (d1 * d1))
        + b12 * std::exp(-0.5 * (a2 * a2) / (d2 * d2))
        + b13 * std::exp(-0.5 * (a3 * a3) / (d3 * d3));
}

inline double passiveForceLengthCurve(double l)
{
    const double e1 = 0.232000797810576, e2 = 12.438535493526128,
        e3 = 1.329470475731338;
    const double power = e2 * (l - e3);
    return e1 * (std::log(std::exp(0.5 * power) + std::exp(-0.5 * power))
        + std::log(std::exp(0.5 * power)));
}

inline double forceVelocityCurve(double v)
{
    const double d1 = -32.51401019139919, d2 = 22.160392466960214,
        d3 = 18.7932134796918, d4 = 6.320952269683997,
        d5 = -0.27671677680513945, d6 = 8.053304562566995;
    return d1 + d2 * std::atan(d3 + d4 * std::atan(d5 + d6 * v));
}

inline double vMaxFactorOf(const Problem& p, int m)
{
    return p.vMaxFactor.size == 1 ? p.vMaxFactor[0] : p.vMaxFactor[m];
}

// calcNormalizedMuscleFiberLengthsAndVelocities
inline void calcFiberLengthsAndVelocities(const Problem& p, const Values& v,
    std::vector<double>* lengths, std::vector<double>* velocities)
{
    const int nt = p.numTrials, nm = p.numMuscles, nf = p.numFrames;
    const std::size_t n = static_cast<std::size_t>(nt) * nm * nf;
    std::vector<double> scaledOptimal(nm), scaledSlack(nm), cosine(nm);
    for (int m = 0; m < nm; ++m) {
        scaledOptimal[m] = p.optimalFiberLength[m]
            * v.optimalFiberLengthScaleFactors[m];
        scaledSlack[m] = p.tendonSlackLength[m]
            * v.tendonSlackLengthScaleFactors[m];
        cosine[m] = std::cos(p.pennationAngle[m]);
    }
    if (lengths) {
        lengths->resize(n);
        for (int f = 0; f < nf; ++f)
            for (int m = 0; m < nm; ++m) {
                const double denominator = scaledOptimal[m] * cosine[m];
                for (int t = 0; t < nt; ++t) {
                    const std::size_t i = idx3(t, m, f, nt, nm);
                    (*lengths)[i] = (p.muscleTendonLength[i] - scaledSlack[m])
                        / denominator;
                }
            }
    }
    if (velocities) {
        velocities->resize(n);
        for (int f = 0; f < nf; ++f)
            for (int m = 0; m < nm; ++m) {
                const double denominator = vMaxFactorOf(p, m)
                    * scaledOptimal[m] * cosine[m];
                for (int t = 0; t < nt; ++t) {
                    const std::size_t i = idx3(t, m, f, nt, nm);
                    (*velocities)[i] = p.muscleTendonVelocity[i] / denominator;
                }
            }
    }
}

// calcPassiveForceLengthCurve and calcMuscleJointMoments
inline void calcForcesAndMoments(const Problem& p, ModeledValues& out)
{
    const int nt = p.numTrials, nm = p.numMuscles, nf = p.numFrames,
        nc = p.numCoordinates;
    const std::size_t n = static_cast<std::size_t>(nt) * nm * nf;
    std::vector<double> cosine(nm);
    for (int m = 0; m < nm; ++m) cosine[m] = std::cos(p.pennationAngle[m]);
    std::vector<double> passive(n), muscleForce(n);
    out.passiveForce.resize(n);
    for (int f = 0; f < nf; ++f)
        for (int m = 0; m < nm; ++m)
            for (int t = 0; t < nt; ++t) {
                const std::size_t i = idx3(t, m, f, nt, nm);
                const double length = out.normalizedFiberLength[i];
                passive[i] = passiveForceLengthCurve(length);
                out.passiveForce[i] = p.maxIsometricForce[m] * cosine[m]
                    * passive[i];
                muscleForce[i] = out.muscleActivations[i]
                    * activeForceLengthCurve(length)
                    * forceVelocityCurve(out.normalizedFiberVelocity[i])
                    + passive[i];
            }
    out.muscleJointMoments.assign(static_cast<std::size_t>(nt) * nc * nf, 0.0);
    for (int f = 0; f < nf; ++f)
        for (int c = 0; c < nc; ++c)
            for (int t = 0; t < nt; ++t) {
                double sum = 0;
                for (int m = 0; m < nm; ++m) {
                    const std::size_t arm = static_cast<std::size_t>(t)
                        + static_cast<std::size_t>(nt) * (c
                        + static_cast<std::size_t>(nc) * (m
                        + static_cast<std::size_t>(nm) * f));
                    sum += p.momentArms[arm] * p.maxIsometricForce[m]
                        * muscleForce[idx3(t, m, f, nt, nm)] * cosine[m];
                }
                out.muscleJointMoments[idx3(t, c, f, nt, nc)] = sum;
            }
}

// Activations, fiber lengths, forces and moments from excitations
inline void completeModeledValues(const Problem& p, const Values& v,
    ModeledValues& out)
{
    calcActivations(p, v, out.muscleExcitations, out.muscleActivations);
    calcFiberLengthsAndVelocities(p, v, &out.normalizedFiberLength,
        &out.normalizedFiberVelocity);
    calcForcesAndMoments(p, out);
}

inline std::vector<double> scaled(const std::vector<double>& v, double factor)
{
    std::vector<double> out(v.size());
    for (std::size_t i = 0; i < v.size(); ++i) out[i] = v[i] / factor;
    return out;
}

// setdiff(1 : numMuscles, [missingEmgChannelGroups{:}]) as 0-based indices
inline std::vector<int> measuredMuscles(const Problem& p)
{
    std::vector<bool> missing(p.numMuscles, false);
    for (const auto& group : p.synergyExtrapolation.missingEmgChannelGroups)
        for (int index : group)
            if (index >= 1 && index <= p.numMuscles) missing[index - 1] = true;
    std::vector<int> out;
    for (int m = 0; m < p.numMuscles; ++m)
        if (!missing[m]) out.push_back(m);
    return out;
}

} // namespace detail

// makeMtpValuesAsStruct
inline Values makeValues(const Problem& p, const double* x, std::size_t nx)
{
    const int count = p.hasSynergyExtrapolation ? 7 : 6;
    if (static_cast<int>(p.primaryValues.size()) < count
            || static_cast<int>(p.isIncluded.size()) < count)
        throw Unsupported("primaryValues or isIncluded is too short");
    std::vector<double>* fields[7];
    Values v;
    fields[0] = &v.electromechanicalDelays;
    fields[1] = &v.activationTimeConstants;
    fields[2] = &v.activationNonlinearityConstants;
    fields[3] = &v.emgScaleFactors;
    fields[4] = &v.optimalFiberLengthScaleFactors;
    fields[5] = &v.tendonSlackLengthScaleFactors;
    fields[6] = &v.synergyWeights;
    for (int index = 0; index < count; ++index) {
        if (p.isIncluded[index] != 0) {
            std::size_t start = 0;
            for (int i = 0; i < index; ++i)
                if (p.isIncluded[i] != 0) start += p.primaryValues[i].size;
            const std::size_t length = p.primaryValues[index].size;
            if (start + length > nx)
                throw Unsupported("design variables are too short");
            fields[index]->assign(x + start, x + start + length);
        } else {
            *fields[index] = detail::toVector(p.primaryValues[index]);
        }
    }
    const std::size_t nm = p.numMuscles;
    if (v.electromechanicalDelays.size() != 1
            && v.electromechanicalDelays.size() != nm)
        throw Unsupported("electromechanical delays have the wrong size");
    for (int i = 1; i < 6; ++i)
        if (fields[i]->size() != nm)
            throw Unsupported("muscle values have the wrong size");
    return v;
}

// calcMtpModeledValues
inline void calcModeledValues(const Problem& p, const Values& v,
    ModeledValues& out)
{
    const std::vector<double> delays =
        detail::scaled(v.electromechanicalDelays, 10);
    detail::evaluateDelayedSplines(p, delays,
        [&p](int t, int m) {
            return p.emgSplines[t + static_cast<std::size_t>(p.numTrials) * m];
        }, out.muscleExcitations);
    const int nt = p.numTrials, nm = p.numMuscles;
    for (std::size_t i = 0; i < out.muscleExcitations.size(); ++i) {
        const int m = static_cast<int>((i / nt) % nm);
        out.muscleExcitations[i] = out.muscleExcitations[i]
            * v.emgScaleFactors[m];
    }
    detail::completeModeledValues(p, v, out);
}

// calcMtpSynXModeledValues (calcMuscleExcitationsSynX with PCA)
inline void calcSynXModeledValues(const Problem& p, const Values& v,
    ModeledValues& out)
{
    const SynergyExtrapolationData& s = p.synergyExtrapolation;
    const int nt = p.numTrials, nm = p.numMuscles, nfe = p.numEmgFrames;
    const int synergies = s.numberOfSynergies;
    const int missingCount = static_cast<int>(s.missingEmgChannelGroups.size());
    const int currentCount = static_cast<int>(s.currentEmgChannelGroups.size());
    const int categories =
        static_cast<int>(s.synergyCategorizationOfTrials.size());
    const int residualCategories =
        static_cast<int>(s.residualCategorizationOfTrials.size());
    const std::vector<double>& weights = v.synergyWeights;
    const std::size_t extrapolationCount = s.numberOfExtrapolationWeights;
    if (extrapolationCount > weights.size())
        throw Unsupported("too few synergy weights");
    // MATLAB only fits the extrapolated excitations into the EMG data when
    // there is one category per trial, each with a single trial.
    if (categories != nt || s.emgDataFrames != nfe
            || static_cast<int>(s.extrapolationCommands.size()) < categories
            || static_cast<int>(s.residualCommands.size()) < residualCategories)
        throw Unsupported("unsupported synergy categorization");
    for (const auto& category : s.synergyCategorizationOfTrials)
        if (category.size() != 1)
            throw Unsupported("unsupported synergy categorization");

    // getUnmeasuredMuscleExcitations: unmeasured(f, j, i) for category i
    const std::size_t rowsPerCategory = static_cast<std::size_t>(s.emgDataFrames)
        * s.synergyCategorizationOfTrials[0].size();
    for (int i = 0; i < categories; ++i)
        if (static_cast<std::size_t>(s.extrapolationCommands[i].rows)
                != rowsPerCategory
                || s.extrapolationCommands[i].cols != synergies)
            throw Unsupported("extrapolation commands have the wrong size");
    for (int r = 0; r < residualCategories; ++r)
        if (s.residualCommands[r].cols != synergies)
            throw Unsupported("residual commands have the wrong size");
    const std::size_t synxRow = static_cast<std::size_t>(synergies + 1)
        * categories;
    if (extrapolationCount != synxRow * missingCount)
        throw Unsupported("synergy weights do not match the categories");
    std::vector<double> unmeasured(rowsPerCategory * missingCount * categories);
    for (int j = 0; j < missingCount; ++j) {
        const double* synxVars = weights.data() + j * synxRow;
        for (int i = 0; i < categories; ++i) {
            const Matrix& commands = s.extrapolationCommands[i];
            const double* w = synxVars
                + static_cast<std::size_t>(i) * (synergies + 1);
            const double offset = w[synergies];
            for (std::size_t r = 0; r < rowsPerCategory; ++r) {
                double sum = 0;
                for (int k = 0; k < synergies; ++k)
                    sum += commands.data[r + static_cast<std::size_t>(k)
                        * commands.rows] * w[k];
                unmeasured[r + rowsPerCategory * (j
                    + static_cast<std::size_t>(missingCount) * i)] =
                    sum + offset;
            }
        }
    }

    // getResidualMuscleExcitation, categories stacked by rows
    const std::size_t residualCount = weights.size() - extrapolationCount;
    if (residualCount != static_cast<std::size_t>(synergies + 1)
            * currentCount * residualCategories)
        throw Unsupported("residual weights do not match the categories");
    const double* resVar = weights.data() + extrapolationCount;
    std::size_t residualRows = 0;
    for (int r = 0; r < residualCategories; ++r)
        residualRows += s.residualCommands[r].rows;
    const std::size_t expandedRows = static_cast<std::size_t>(nfe) * nt;
    if (residualRows != expandedRows)
        throw Unsupported("residual commands do not cover the trials");
    std::vector<double> residual(residualRows * currentCount);
    std::size_t rowOffset = 0;
    for (int r = 0; r < residualCategories; ++r) {
        const Matrix& commands = s.residualCommands[r];
        for (int c = 0; c < currentCount; ++c) {
            const double* w = resVar + static_cast<std::size_t>(synergies + 1)
                * (c + static_cast<std::size_t>(currentCount) * r);
            for (int row = 0; row < commands.rows; ++row) {
                double sum = 0;
                for (int k = 0; k < synergies; ++k)
                    sum += commands.data[row + static_cast<std::size_t>(k)
                        * commands.rows] * w[k];
                residual[rowOffset + row + residualRows * c] =
                    sum + w[synergies];
            }
        }
        rowOffset += commands.rows;
    }

    // updateEmgSignals on round(emgDataExpanded, 4), then the scale factors
    const std::size_t n = static_cast<std::size_t>(nt) * nm * nfe;
    std::vector<double> emg(n);
    for (std::size_t i = 0; i < n; ++i)
        emg[i] = std::round(s.emgDataExpanded[i] * 1e4) / 1e4;
    const int lowest = detail::lowestIndex(p.normalizedFiberLengthGroups);
    for (int i = 0; i < missingCount; ++i)
        for (int index : s.missingEmgChannelGroups[i]) {
            const int m = index - lowest - 1;
            if (m < 0 || m >= nm)
                throw Unsupported("missing EMG channel index out of range");
            for (int f = 0; f < nfe; ++f)
                for (int t = 0; t < nt; ++t)
                    emg[detail::idx3(t, m, f, nt, nm)] = unmeasured[f
                        + rowsPerCategory * (i
                        + static_cast<std::size_t>(missingCount) * t)];
        }
    for (std::size_t i = 0; i < n; ++i) {
        const int m = static_cast<int>((i / nt) % nm);
        emg[i] = emg[i] * v.emgScaleFactors[m];
    }

    // distributeResidualExcitations
    std::vector<double> expanded(expandedRows * nm, 0.0);
    for (int i = 0; i < currentCount; ++i)
        for (int index : s.currentEmgChannelGroups[i]) {
            if (index < 1 || index > nm)
                throw Unsupported("current EMG channel index out of range");
            std::copy(residual.begin() + expandedRows * i,
                residual.begin() + expandedRows * (i + 1),
                expanded.begin() + expandedRows * (index - 1));
        }
    out.muscleExcitationsNoTDelay.resize(n);
    for (int f = 0; f < nfe; ++f)
        for (int m = 0; m < nm; ++m)
            for (int t = 0; t < nt; ++t) {
                const std::size_t i = detail::idx3(t, m, f, nt, nm);
                out.muscleExcitationsNoTDelay[i] = emg[i] + expanded[f
                    + static_cast<std::size_t>(nfe) * t + expandedRows * m];
            }

    // createEmgSignals: splines through every fourth frame
    std::vector<std::vector<double>> breaks(static_cast<std::size_t>(nt) * nm),
        coefs(static_cast<std::size_t>(nt) * nm);
    std::vector<Spline> splines(static_cast<std::size_t>(nt) * nm);
    for (int m = 0; m < nm; ++m)
        for (int t = 0; t < nt; ++t) {
            std::vector<double> x, y;
            for (int f = 0; f < nfe; f += 4) {
                x.push_back(p.emgTime[t + static_cast<std::size_t>(nt) * f]);
                y.push_back(out.muscleExcitationsNoTDelay[
                    detail::idx3(t, m, f, nt, nm)]);
            }
            const std::size_t k = t + static_cast<std::size_t>(nt) * m;
            Spline& spline = splines[k];
            detail::makeSpline(x, y, breaks[k], coefs[k], spline.pieces,
                spline.order);
            spline.breaks = breaks[k].data();
            spline.coefs = coefs[k].data();
        }
    // evaluateEmgSplines
    const std::vector<double> delays =
        detail::scaled(v.electromechanicalDelays, 10);
    detail::evaluateDelayedSplines(p, delays,
        [&splines, nt](int t, int m) {
            return splines[t + static_cast<std::size_t>(nt) * m];
        }, out.muscleExcitations);
    detail::completeModeledValues(p, v, out);
}

namespace detail {

inline double momentTrackingCost(const Problem& p,
    const ModeledValues& modeled, const CostTerm& term, double defaultError)
{
    if (!p.inverseDynamicsMoments)
        throw Unsupported("inverseDynamicsMoments is missing");
    const double errorCenter = term.errorCenterOr(0);
    const double maxError = term.maxError(defaultError);
    const std::size_t n = modeled.muscleJointMoments.size();
    const double count = static_cast<double>(n);
    double sum = 0;
    for (std::size_t i = 0; i < n; ++i) {
        const double error = modeled.muscleJointMoments[i]
            - p.inverseDynamicsMoments[i];
        const double scaledError = (error - errorCenter) / maxError;
        double cost = scaledError * scaledError / count;
        if (std::isnan(cost)) cost = 0;
        sum += cost;
    }
    return sum;
}

// value - target with target = error center or the initial guess
inline double parameterDeviationCost(const std::vector<double>& value,
    const std::vector<double>& initialGuess, const CostTerm& term,
    double defaultError)
{
    const double maxError = term.maxError(defaultError);
    const std::vector<double> target = term.usesErrorCenter()
        ? std::vector<double>{term.errorCenter} : initialGuess;
    return deviationCost(subtract(value, target), 0, maxError);
}

// The grouped shape deviations are grown group by group,
// x(:, index : index + groupSize - 1, :) = trials x groupSize x frames.
// With one trial and a one-muscle first group MATLAB creates x as
// frames x 1, and a later group with more muscles then fails to assign
// (MATLAB:subsassigndimmismatch). Such problems use MATLAB.
inline void checkGroupedShapeAssignment(const Problem& p, const Groups& groups)
{
    if (p.numTrials != 1 || groups.empty() || groups[0].size() != 1) return;
    for (const auto& group : groups)
        if (group.size() > 1 && static_cast<int>(group.size()) != p.numFrames)
            throw Unsupported("MATLAB cannot assign the grouped deviations");
}

inline const Groups& requireGroups(bool has, const Groups& groups,
    const char* name)
{
    if (!has) throw Unsupported(std::string(name) + " is missing");
    return groups;
}

inline double groupedParameterCost(const std::vector<double>& values,
    const Groups& groups, const CostTerm& term, double defaultError)
{
    const std::vector<double> deviations = differencesInGroups(values, groups);
    return deviationCost(deviations, term.errorCenterOr(0),
        term.maxError(defaultError));
}

inline double normalizedFiberLengthDeviationCost(const Problem& p,
    const ModeledValues& modeled, const CostTerm& term)
{
    if (!p.normalizedFiberLength)
        throw Unsupported("normalizedFiberLength is missing");
    const double errorCenter = term.errorCenterOr(0);
    const double maxError = term.maxError(0.1);
    const int nt = p.numTrials, nm = p.numMuscles, nf = p.numFrames;
    const std::vector<double>& optimized = modeled.normalizedFiberLength;
    const double* original = p.normalizedFiberLength;
    // calcMagnitudeDeviations
    std::vector<double> magnitude(static_cast<std::size_t>(nm) * nf);
    for (int f = 0; f < nf; ++f)
        for (int m = 0; m < nm; ++m) {
            double sumOptimized = 0, sumOriginal = 0;
            for (int t = 0; t < nt; ++t) sumOptimized += optimized[idx3(t, m, f, nt, nm)];
            for (int t = 0; t < nt; ++t) sumOriginal += original[idx3(t, m, f, nt, nm)];
            magnitude[m + static_cast<std::size_t>(nm) * f] =
                sumOptimized / nt - sumOriginal / nt;
        }
    // calcShapeDeviations
    auto muscleMeans = [&](auto value) {
        std::vector<double> means(nm);
        for (int m = 0; m < nm; ++m) {
            double sumFrames = 0;
            for (int f = 0; f < nf; ++f) {
                double sumTrials = 0;
                for (int t = 0; t < nt; ++t) sumTrials += value(idx3(t, m, f, nt, nm));
                sumFrames += sumTrials / nt;
            }
            means[m] = sumFrames / nf;
        }
        return means;
    };
    const std::vector<double> optimizedMeans =
        muscleMeans([&](std::size_t i) { return optimized[i]; });
    const std::vector<double> originalMeans =
        muscleMeans([&](std::size_t i) { return original[i]; });
    std::vector<double> shape(optimized.size());
    for (int f = 0; f < nf; ++f)
        for (int m = 0; m < nm; ++m)
            for (int t = 0; t < nt; ++t) {
                const std::size_t i = idx3(t, m, f, nt, nm);
                shape[i] = (optimized[i] - optimizedMeans[m])
                    - (original[i] - originalMeans[m]);
            }
    return deviationCost(magnitude, errorCenter, maxError)
        + deviationCost(shape, errorCenter, maxError);
}

// calcMinimum/MaximumNormalizedFiberLengthMtpDeviationCost
inline double fiberLengthLimitCost(const Problem& p,
    const ModeledValues& modeled, const CostTerm& term, bool maximum)
{
    if (maximum ? !p.hasMaxNormalizedMuscleFiberLength
            : !p.hasMinNormalizedMuscleFiberLength)
        throw Unsupported("normalized muscle fiber length limit is missing");
    const double limit = maximum ? p.maxNormalizedMuscleFiberLength
        : p.minNormalizedMuscleFiberLength;
    const int nt = p.numTrials, nm = p.numMuscles, nf = p.numFrames;
    std::vector<double> extreme(static_cast<std::size_t>(nt) * nm);
    for (int m = 0; m < nm; ++m)
        for (int t = 0; t < nt; ++t) {
            // max / min over frames, omitting NaN
            double value = std::numeric_limits<double>::quiet_NaN();
            for (int f = 0; f < nf; ++f) {
                const double x = modeled.normalizedFiberLength[idx3(t, m, f, nt, nm)];
                if (std::isnan(x)) continue;
                if (std::isnan(value) || (maximum ? x > value : x < value))
                    value = x;
            }
            if (maximum ? value < limit : value > limit) value = 0;
            extreme[t + static_cast<std::size_t>(nt) * m] = value;
        }
    return deviationCost(extreme, term.errorCenterOr(0), term.maxError(0.05));
}

inline double passiveForceCost(const ModeledValues& modeled,
    const CostTerm& term)
{
    return deviationCost(modeled.passiveForce, term.errorCenterOr(0),
        term.maxError(50));
}

inline double muscleExcitationMinimizationCost(const Problem& p,
    const ModeledValues& synx, const CostTerm& term)
{
    const double errorCenter = term.errorCenterOr(0.5);
    const double maxError = term.maxError(0.25);
    const int nt = p.numTrials, nm = p.numMuscles, nfe = p.numEmgFrames;
    const std::vector<int> muscles = measuredMuscles(p);
    const double factor = 30 / maxError;
    const double root = std::sqrt(0.1);
    double sum = 0;
    for (int f = p.numPaddingFrames; f < nfe - p.numPaddingFrames; ++f)
        for (int m : muscles)
            for (int t = 0; t < nt; ++t) {
                const double x = synx.muscleExcitationsNoTDelay[idx3(t, m, f, nt, nm)];
                double cost = factor * std::pow(x - errorCenter, 8.0);
                if (std::isnan(cost)) cost = 0;
                const double scaledCost = root * cost;
                sum += scaledCost * scaledCost;
            }
    return sum;
}

// calcNormalizedFiberLengthGroupedSimilarityCost
inline double groupedFiberLengthCost(const Problem& p,
    const ModeledValues& modeled, const CostTerm& term)
{
    const Groups& groups = requireGroups(p.hasNormalizedFiberLengthGroups,
        p.normalizedFiberLengthGroups, "normalizedFiberLengthGroups");
    if (!p.normalizedFiberLength)
        throw Unsupported("normalizedFiberLength is missing");
    if (groups.empty()) throw Unsupported("no normalized fiber length groups");
    checkGroupedShapeAssignment(p, groups);
    const int nt = p.numTrials, nm = p.numMuscles, nf = p.numFrames;
    const int lowest = lowestIndex(groups);
    const int total = totalGroupSize(groups);
    std::vector<double> magnitude(total);
    std::vector<double> shape(static_cast<std::size_t>(nt) * total * nf);
    const std::vector<double>& optimized = modeled.normalizedFiberLength;
    const double* original = p.normalizedFiberLength;
    int index = 0;
    for (const auto& group : groups) {
        const int g = static_cast<int>(group.size());
        std::vector<int> muscles(g);
        for (int k = 0; k < g; ++k) {
            muscles[k] = group[k] - lowest - 1;
            if (muscles[k] < 0 || muscles[k] >= nm)
                throw Unsupported("group index out of range");
        }
        // mean(originalCurves, "all")
        double sumAll = 0;
        for (int f = 0; f < nf; ++f)
            for (int k = 0; k < g; ++k)
                for (int t = 0; t < nt; ++t)
                    sumAll += original[idx3(t, muscles[k], f, nt, nm)];
        const double meanAll = sumAll / (static_cast<double>(nt) * g * nf);
        // mean(mean(x, 1), 3) per muscle of the group
        auto groupMeans = [&](auto value) {
            std::vector<double> means(g);
            for (int k = 0; k < g; ++k) {
                double sumFrames = 0;
                for (int f = 0; f < nf; ++f) {
                    double sumTrials = 0;
                    for (int t = 0; t < nt; ++t)
                        sumTrials += value(idx3(t, muscles[k], f, nt, nm));
                    sumFrames += sumTrials / nt;
                }
                means[k] = sumFrames / nf;
            }
            return means;
        };
        const std::vector<double> optimizedMeans =
            groupMeans([&](std::size_t i) { return optimized[i]; });
        const std::vector<double> originalMeans =
            groupMeans([&](std::size_t i) { return original[i]; });
        // calcMeanDeviations
        std::vector<double> difference(g);
        for (int k = 0; k < g; ++k)
            difference[k] = (optimizedMeans[k] - meanAll)
                - (originalMeans[k] - meanAll);
        const double meanDifference = meanOf(difference);
        for (int k = 0; k < g; ++k)
            magnitude[index + k] = difference[k] - meanDifference;
        // calcMeanShapeDeviations
        for (int f = 0; f < nf; ++f)
            for (int t = 0; t < nt; ++t) {
                double sumShapes = 0;
                for (int k = 0; k < g; ++k)
                    sumShapes += optimized[idx3(t, muscles[k], f, nt, nm)]
                        - optimizedMeans[k];
                const double meanShape = sumShapes / g;
                for (int k = 0; k < g; ++k)
                    shape[idx3(t, index + k, f, nt, total)] =
                        (optimized[idx3(t, muscles[k], f, nt, nm)]
                        - optimizedMeans[k]) - meanShape;
            }
        index += g;
    }
    const double errorCenter = term.errorCenterOr(0);
    const double maxError = term.maxError(0.05);
    return deviationCost(magnitude, errorCenter, maxError)
        + deviationCost(shape, errorCenter, maxError);
}

// calcActivationSimilarityCost
inline double activationSimilarityCost(const Problem& p,
    const ModeledValues& modeled, const CostTerm& term)
{
    const Groups& groups = requireGroups(p.hasActivationGroups,
        p.activationGroups, "activationGroups");
    if (groups.empty()) throw Unsupported("no activation groups");
    checkGroupedShapeAssignment(p, groups);
    const int nt = p.numTrials, nm = p.numMuscles, nf = p.numFrames;
    const int lowest = lowestIndex(groups);
    const int total = totalGroupSize(groups);
    std::vector<double> magnitude(total);
    std::vector<double> shape(static_cast<std::size_t>(nt) * total * nf);
    const std::vector<double>& activations = modeled.muscleActivations;
    int index = 0;
    for (const auto& group : groups) {
        const int g = static_cast<int>(group.size());
        std::vector<int> muscles(g);
        for (int k = 0; k < g; ++k) {
            muscles[k] = group[k] - lowest - 1;
            if (muscles[k] < 0 || muscles[k] >= nm)
                throw Unsupported("group index out of range");
        }
        std::vector<double> means(g);
        for (int k = 0; k < g; ++k) {
            double sumFrames = 0;
            for (int f = 0; f < nf; ++f) {
                double sumTrials = 0;
                for (int t = 0; t < nt; ++t)
                    sumTrials += activations[idx3(t, muscles[k], f, nt, nm)];
                sumFrames += sumTrials / nt;
            }
            means[k] = sumFrames / nf;
        }
        const double meanOfMeans = meanOf(means);
        for (int k = 0; k < g; ++k) magnitude[index + k] = means[k] - meanOfMeans;
        for (int f = 0; f < nf; ++f)
            for (int t = 0; t < nt; ++t) {
                double sumShapes = 0;
                for (int k = 0; k < g; ++k)
                    sumShapes += activations[idx3(t, muscles[k], f, nt, nm)]
                        - means[k];
                const double meanShape = sumShapes / g;
                for (int k = 0; k < g; ++k)
                    shape[idx3(t, index + k, f, nt, total)] =
                        (activations[idx3(t, muscles[k], f, nt, nm)]
                        - means[k]) - meanShape;
            }
        index += g;
    }
    const double errorCenter = term.errorCenterOr(0);
    const double maxError = term.maxError(0.1);
    return deviationCost(magnitude, errorCenter, maxError)
        + deviationCost(shape, errorCenter, maxError);
}

// calcSynergyExtrapolationMuscleActivationCost
inline double extrapolatedActivationCost(const Problem& p,
    const ModeledValues& synx, const CostTerm& term)
{
    const int nt = p.numTrials, nm = p.numMuscles, nf = p.numFrames;
    const int lowest = lowestIndex(p.normalizedFiberLengthGroups);
    std::vector<int> muscles;
    for (const auto& group : p.synergyExtrapolation.missingEmgChannelGroups)
        for (int index : group) {
            const int m = index - lowest - 1;
            if (m < 0 || m >= nm) throw Unsupported("missing index out of range");
            muscles.push_back(m);
        }
    const int k = static_cast<int>(muscles.size());
    std::vector<double> selected(static_cast<std::size_t>(nt) * k * nf);
    for (int f = 0; f < nf; ++f)
        for (int j = 0; j < k; ++j)
            for (int t = 0; t < nt; ++t)
                selected[idx3(t, j, f, nt, k)] =
                    synx.muscleActivations[idx3(t, muscles[j], f, nt, nm)];
    return deviationCost(selected, term.errorCenterOr(0), term.maxError(0.3));
}

// calcResidualMuscleActivationCost
inline double residualActivationCost(const Problem& p,
    const ModeledValues& synx, const ModeledValues& modeled,
    const CostTerm& term)
{
    const int nt = p.numTrials, nm = p.numMuscles, nf = p.numFrames;
    const std::vector<int> muscles = measuredMuscles(p);
    const int k = static_cast<int>(muscles.size());
    std::vector<double> difference(static_cast<std::size_t>(nt) * k * nf);
    for (int f = 0; f < nf; ++f)
        for (int j = 0; j < k; ++j)
            for (int t = 0; t < nt; ++t) {
                const std::size_t i = idx3(t, muscles[j], f, nt, nm);
                difference[idx3(t, j, f, nt, k)] =
                    synx.muscleActivations[i] - modeled.muscleActivations[i];
            }
    return deviationCost(difference, term.errorCenterOr(0), term.maxError(0.3));
}

} // namespace detail

// calcMtpCost
inline double calcMtpCost(const Problem& p, const Values& v,
    const ModeledValues* synx, const ModeledValues& modeled)
{
    using namespace detail;
    const bool hasSynX = p.hasSynergyExtrapolation;
    const ModeledValues& current = hasSynX ? *synx : modeled;
    double totalCost = 0;
    for (const CostTerm& term : p.costTerms) {
        double cost = 0;
        switch (term.type) {
        case CostType::MomentTrackingSynX:
            if (hasSynX) cost = momentTrackingCost(p, *synx, term, 2);
            break;
        case CostType::MomentTracking:
            cost = momentTrackingCost(p, modeled, term, 2.5);
            break;
        case CostType::ActivationTimeConstantDeviation: {
            const double maxError = term.maxError(0.02);
            std::vector<double> target;
            if (term.usesErrorCenter()) target = {term.errorCenter};
            else target = scaled(toVector(p.primaryValues[1]), 100);
            cost = deviationCost(subtract(scaled(v.activationTimeConstants,
                100), target), 0, maxError);
            break;
        }
        case CostType::ActivationNonlinearityDeviation:
            cost = parameterDeviationCost(v.activationNonlinearityConstants,
                toVector(p.primaryValues[2]), term, 0.1);
            break;
        case CostType::OptimalFiberLengthDeviation:
        case CostType::TendonSlackLengthDeviation: {
            const bool optimal =
                term.type == CostType::OptimalFiberLengthDeviation;
            const Vector& length = optimal ? p.optimalFiberLength
                : p.tendonSlackLength;
            const std::vector<double>& factors = optimal
                ? v.optimalFiberLengthScaleFactors
                : v.tendonSlackLengthScaleFactors;
            const double center = term.usesErrorCenter() ? term.errorCenter : 1;
            std::vector<double> deviation(length.size);
            for (std::size_t m = 0; m < length.size; ++m)
                deviation[m] = length[m] * factors[m] - center * length[m];
            cost = deviationCost(deviation, 0, term.maxError(0.1));
            break;
        }
        case CostType::EmgScaleFactorDeviation:
            cost = parameterDeviationCost(v.emgScaleFactors,
                toVector(p.primaryValues[3]), term, 0.2);
            break;
        case CostType::ElectromechanicalDelayDeviation:
            if (!p.electromechanicalDelays.data)
                throw Unsupported("electromechanicalDelays is missing");
            cost = parameterDeviationCost(v.electromechanicalDelays,
                toVector(p.electromechanicalDelays), term, 0.1);
            break;
        case CostType::NormalizedFiberLengthDeviation:
            cost = normalizedFiberLengthDeviationCost(p, current, term);
            break;
        case CostType::MinimumNormalizedFiberLengthDeviation:
            cost = fiberLengthLimitCost(p, current, term, false);
            break;
        case CostType::MaximumNormalizedFiberLengthDeviation:
            cost = fiberLengthLimitCost(p, current, term, true);
            break;
        case CostType::PassiveForceMinimization:
            cost = passiveForceCost(current, term);
            break;
        case CostType::MuscleExcitationMinimization:
            if (hasSynX) cost = muscleExcitationMinimizationCost(p, *synx, term);
            break;
        case CostType::GroupedNormalizedFiberLengthSimilarity:
            cost = groupedFiberLengthCost(p, current, term);
            break;
        case CostType::GroupedEmgScaleFactorSimilarity:
            cost = groupedParameterCost(v.emgScaleFactors,
                requireGroups(p.hasEmgParameterGroups, p.emgParameterGroups,
                "emgParameterGroups"), term, 0.1);
            break;
        case CostType::GroupedElectromechanicalDelaySimilarity:
            if (v.electromechanicalDelays.size() == 1) {
                cost = 0;
            } else {
                cost = groupedParameterCost(v.electromechanicalDelays,
                    requireGroups(p.hasEmgParameterGroups,
                    p.emgParameterGroups, "emgParameterGroups"), term, 0.2);
            }
            break;
        case CostType::GroupedActivationTimeConstantSimilarity:
            cost = groupedParameterCost(scaled(v.activationTimeConstants, 100),
                requireGroups(p.hasActivationGroups, p.activationGroups,
                "activationGroups"), term, 0.02);
            break;
        case CostType::GroupedActivationNonlinearitySimilarity:
            cost = groupedParameterCost(v.activationNonlinearityConstants,
                requireGroups(p.hasActivationGroups, p.activationGroups,
                "activationGroups"), term, 0.1);
            break;
        case CostType::GroupedActivationSimilarity:
            cost = activationSimilarityCost(p, current, term);
            break;
        case CostType::ExtrapolatedMuscleActivationMinimization:
            if (hasSynX) cost = extrapolatedActivationCost(p, *synx, term);
            break;
        case CostType::ResidualMuscleActivationMinimization:
            if (hasSynX) cost = residualActivationCost(p, *synx, modeled, term);
            break;
        }
        totalCost = totalCost + cost;
    }
    if (std::isinf(totalCost)) totalCost = 1e100;
    return totalCost;
}

// computeMuscleTendonCostFunction
inline double calcCost(const Problem& p, const double* x, std::size_t nx)
{
    const Values v = makeValues(p, x, nx);
    ModeledValues modeled;
    calcModeledValues(p, v, modeled);
    if (p.hasSynergyExtrapolation) {
        ModeledValues synx;
        calcSynXModeledValues(p, v, synx);
        return calcMtpCost(p, v, &synx, modeled);
    }
    return calcMtpCost(p, v, nullptr, modeled);
}

// calcMuscleTendonNonLinearConstraints: c = [softmax, softmin] per muscle
inline std::vector<double> calcConstraints(const Problem& p, const double* x,
    std::size_t nx)
{
    const Values v = makeValues(p, x, nx);
    std::vector<double> lengths;
    detail::calcFiberLengthsAndVelocities(p, v, &lengths, nullptr);
    const int nt = p.numTrials, nm = p.numMuscles, nf = p.numFrames;
    std::vector<double> c(2 * static_cast<std::size_t>(nm));
    for (int m = 0; m < nm; ++m) {
        double sumMax = 0, sumMin = 0;
        for (int f = 0; f < nf; ++f)
            for (int t = 0; t < nt; ++t) {
                const double l = lengths[detail::idx3(t, m, f, nt, nm)];
                sumMax += std::exp(500 * (l - 1.3));
                sumMin += std::exp(500 * (0.3 - l));
            }
        c[m] = std::log(sumMax) / 500;
        c[nm + m] = std::log(sumMin) / 500;
    }
    for (double& value : c) {
        if (value < -1000) value = -1;
        if (value > 1000) value = 1;
    }
    return c;
}

} // namespace mtp
