// This file is part of the NMSM Pipeline, see file for full license.
//
// MEX wrapper for the Muscle Tendon Personalization cost evaluation in
// MtpCore.h. It reads the MATLAB arguments of
// computeMuscleTendonCostFunction.m and
// calcMuscleTendonNonLinearConstraints.m into an mtp::Problem (views into
// the MATLAB arrays, nothing is copied, so there is no state to keep
// between calls) and evaluates it.
//
// Usage:
//   cost = mtpModeledValuesMexWindows("cost", secondaryValues, ...
//       primaryValues, isIncluded, inputs, params)
//   c = mtpModeledValuesMexWindows("constraints", secondaryValues, ...
//       primaryValues, isIncluded, inputs)
//   [modeledValues, synxModeledValues] = mtpModeledValuesMexWindows( ...
//       "modeled", secondaryValues, primaryValues, isIncluded, inputs)
//   mtpModeledValuesMexWindows("parse", secondaryValues, primaryValues, ...
//       isIncluded, inputs, params)   % only reads the problem (timing)
// "modeled" returns the fields of calcMtpModeledValues and
// calcMtpSynXModeledValues (synxModeledValues is [] without synergy
// extrapolation); it is meant for testing.
//
// An error with identifier "nmsm:mtpMex:unsupported" means the problem or
// this evaluation is outside what the MEX implements exactly (see
// MtpCore.h); the MATLAB caller then uses its MATLAB implementation. Any
// other error is a problem with the arguments.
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
#include "MtpCore.h"

#include <cctype>
#include <cmath>
#include <string>
#include <vector>

namespace {

using mtp::Unsupported;

bool isRealDouble(const mxArray* a)
{
    return a && mxIsDouble(a) && !mxIsComplex(a) && !mxIsSparse(a);
}

// Dimensions padded with trailing ones to at least n entries
std::vector<std::size_t> dimensions(const mxArray* a, std::size_t n)
{
    const std::size_t count = mxGetNumberOfDimensions(a);
    const mwSize* dims = mxGetDimensions(a);
    std::vector<std::size_t> out(std::max(count, n), 1);
    for (std::size_t i = 0; i < count; ++i) out[i] = dims[i];
    return out;
}

bool hasDimensions(const mxArray* a, const std::vector<std::size_t>& expected)
{
    if (!isRealDouble(a)) return false;
    const std::vector<std::size_t> dims = dimensions(a, expected.size());
    if (dims.size() != expected.size()) return false;
    return dims == expected;
}

const mxArray* getField(const mxArray* s, const char* name)
{
    return mxGetField(s, 0, name);
}

const mxArray* requireField(const mxArray* s, const char* name)
{
    const mxArray* value = mxGetField(s, 0, name);
    if (!value) throw Unsupported(std::string(name) + " is missing");
    return value;
}

// 1 x n double vector (MATLAB values are row vectors)
mtp::Vector rowVector(const mxArray* a, const char* name)
{
    if (!isRealDouble(a) || mxGetNumberOfDimensions(a) != 2
            || (mxGetM(a) != 1 && mxGetNumberOfElements(a) != 0))
        throw Unsupported(std::string(name) + " is not a double row vector");
    return {mxGetPr(a), mxGetNumberOfElements(a)};
}

double scalar(const mxArray* a, const char* name)
{
    if (!isRealDouble(a) || mxGetNumberOfElements(a) != 1)
        throw Unsupported(std::string(name) + " is not a double scalar");
    return mxGetScalar(a);
}

int integer(const mxArray* a, const char* name)
{
    const double value = scalar(a, name);
    if (value != std::floor(value) || value < 0 || value > 1e9)
        throw Unsupported(std::string(name) + " is not a whole number");
    return static_cast<int>(value);
}

// MATLAB "if value" for a scalar logical or double
bool truthy(const mxArray* a, const char* name)
{
    if (!a || mxGetNumberOfElements(a) != 1 || mxIsComplex(a)
            || !(mxIsLogical(a) || mxIsDouble(a)))
        throw Unsupported(std::string(name) + " is not a logical scalar");
    const double value = mxGetScalar(a);
    if (std::isnan(value)) throw Unsupported(std::string(name) + " is NaN");
    return value != 0;
}

std::string text(const mxArray* a, const char* name)
{
    if (a && mxIsChar(a)) {
        char* chars = mxArrayToUTF8String(a);
        if (!chars) throw Unsupported(std::string(name) + " is not text");
        std::string out(chars);
        mxFree(chars);
        return out;
    }
    if (a && mxIsClass(a, "string") && mxGetNumberOfElements(a) == 1) {
        mxArray* in = const_cast<mxArray*>(a);
        mxArray* out = nullptr;
        if (mexCallMATLAB(1, &out, 1, &in, "char") != 0 || !out)
            throw Unsupported(std::string(name) + " is not text");
        std::string result;
        try {
            result = text(out, name);
        } catch (...) {
            mxDestroyArray(out);
            throw;
        }
        mxDestroyArray(out);
        return result;
    }
    throw Unsupported(std::string(name) + " is not text");
}

// Cell array of row vectors of whole numbers
mtp::Groups groups(const mxArray* a, const char* name)
{
    if (!mxIsCell(a)) throw Unsupported(std::string(name) + " is not a cell");
    if (mxGetNumberOfElements(a) != 0 && mxGetM(a) != 1)
        throw Unsupported(std::string(name) + " is not a row cell");
    mtp::Groups out(mxGetNumberOfElements(a));
    for (std::size_t i = 0; i < out.size(); ++i) {
        const mxArray* cell = mxGetCell(a, i);
        if (!cell) throw Unsupported(std::string(name) + " has an empty cell");
        const mtp::Vector values = rowVector(cell, name);
        if (values.size == 0)
            throw Unsupported(std::string(name) + " has an empty group");
        for (std::size_t j = 0; j < values.size; ++j) {
            const double v = values[j];
            if (v != std::floor(v) || std::fabs(v) > 1e9)
                throw Unsupported(std::string(name) + " has a non-integer");
            out[i].push_back(static_cast<int>(v));
        }
    }
    return out;
}

std::vector<mtp::Matrix> matrices(const mxArray* a, const char* name)
{
    if (!mxIsCell(a)) throw Unsupported(std::string(name) + " is not a cell");
    std::vector<mtp::Matrix> out(mxGetNumberOfElements(a));
    for (std::size_t i = 0; i < out.size(); ++i) {
        const mxArray* cell = mxGetCell(a, i);
        if (!isRealDouble(cell) || mxGetNumberOfDimensions(cell) != 2)
            throw Unsupported(std::string(name) + " has a non-matrix");
        out[i] = {mxGetPr(cell), static_cast<int>(mxGetM(cell)),
            static_cast<int>(mxGetN(cell))};
    }
    return out;
}

void readSplines(const mxArray* a, mtp::Problem& p)
{
    if (!mxIsCell(a) || mxGetNumberOfDimensions(a) != 2
            || mxGetM(a) != static_cast<std::size_t>(p.numTrials)
            || mxGetN(a) != static_cast<std::size_t>(p.numMuscles))
        throw Unsupported("emgSplines is not a trials x muscles cell");
    p.emgSplines.resize(mxGetNumberOfElements(a));
    for (std::size_t i = 0; i < p.emgSplines.size(); ++i) {
        const mxArray* pp = mxGetCell(a, i);
        if (!pp || !mxIsStruct(pp) || mxGetNumberOfElements(pp) != 1)
            throw Unsupported("emgSplines has a non-pp entry");
        const mxArray* breaks = getField(pp, "breaks");
        const mxArray* coefs = getField(pp, "coefs");
        const mxArray* dim = getField(pp, "dim");
        const int pieces = integer(requireField(pp, "pieces"), "pp.pieces");
        const int order = integer(requireField(pp, "order"), "pp.order");
        if (!isRealDouble(breaks) || !isRealDouble(coefs) || !isRealDouble(dim)
                || pieces < 1 || order < 1
                || mxGetNumberOfElements(breaks)
                    != static_cast<std::size_t>(pieces) + 1
                || mxGetNumberOfElements(coefs)
                    != static_cast<std::size_t>(pieces) * order)
            throw Unsupported("emgSplines has an unexpected pp");
        double dims = 1;
        for (std::size_t j = 0; j < mxGetNumberOfElements(dim); ++j)
            dims *= mxGetPr(dim)[j];
        if (dims != 1) throw Unsupported("emgSplines is not scalar valued");
        p.emgSplines[i] = {mxGetPr(breaks), mxGetPr(coefs), pieces, order};
    }
}

mtp::Vector muscleVector(const mxArray* inputs, const char* name, int muscles)
{
    const mtp::Vector v = rowVector(requireField(inputs, name), name);
    if (v.size != static_cast<std::size_t>(muscles))
        throw Unsupported(std::string(name) + " has the wrong size");
    return v;
}

void readCostTerms(const mxArray* params, mtp::Problem& p)
{
    const mxArray* terms = requireField(params, "costTerms");
    if (!mxIsCell(terms)) throw Unsupported("costTerms is not a cell");
    for (std::size_t i = 0; i < mxGetNumberOfElements(terms); ++i) {
        const mxArray* t = mxGetCell(terms, i);
        if (!t || !mxIsStruct(t) || mxGetNumberOfElements(t) != 1)
            throw Unsupported("cost term is not a struct");
        if (!truthy(requireField(t, "isEnabled"), "isEnabled")) continue;
        mtp::CostTerm term;
        if (!mtp::costTypeFromName(text(requireField(t, "type"), "type"),
                term.type))
            throw Unsupported("cost term type is not valid for MTP");
        if (const mxArray* v = getField(t, "maxAllowableError")) {
            term.hasMaxAllowableError = true;
            term.maxAllowableError = scalar(v, "maxAllowableError");
        }
        if (const mxArray* v = getField(t, "errorCenter")) {
            term.hasErrorCenter = true;
            term.errorCenter = scalar(v, "errorCenter");
        }
        if (const mxArray* v = getField(t, "hasErrorCenter"))
            term.hasErrorCenterFlag = truthy(v, "hasErrorCenter") ? 1 : 0;
        p.costTerms.push_back(term);
    }
    if (const mxArray* v = getField(params, "maxNormalizedMuscleFiberLength")) {
        p.hasMaxNormalizedMuscleFiberLength = true;
        p.maxNormalizedMuscleFiberLength =
            scalar(v, "maxNormalizedMuscleFiberLength");
    }
    if (const mxArray* v = getField(params, "minNormalizedMuscleFiberLength")) {
        p.hasMinNormalizedMuscleFiberLength = true;
        p.minNormalizedMuscleFiberLength =
            scalar(v, "minNormalizedMuscleFiberLength");
    }
}

void readSynergyExtrapolation(const mxArray* inputs, mtp::Problem& p)
{
    const mxArray* synx = getField(inputs, "synergyExtrapolation");
    if (!synx) return;
    if (!mxIsStruct(synx) || mxGetNumberOfElements(synx) != 1)
        throw Unsupported("synergyExtrapolation is not a struct");
    p.hasSynergyExtrapolation = true;
    mtp::SynergyExtrapolationData& s = p.synergyExtrapolation;
    std::string method = text(requireField(synx, "matrixFactorizationMethod"),
        "matrixFactorizationMethod");
    for (char& c : method) c = static_cast<char>(std::toupper(
        static_cast<unsigned char>(c)));
    if (method != "PCA")
        throw Unsupported("only PCA synergy extrapolation is implemented");
    s.numberOfSynergies = integer(requireField(synx, "numberOfSynergies"),
        "numberOfSynergies");
    s.missingEmgChannelGroups = groups(requireField(synx,
        "missingEmgChannelGroups"), "missingEmgChannelGroups");
    s.currentEmgChannelGroups = groups(requireField(synx,
        "currentEmgChannelGroups"), "currentEmgChannelGroups");
    s.synergyCategorizationOfTrials = groups(requireField(synx,
        "synergyCategorizationOfTrials"), "synergyCategorizationOfTrials");
    s.residualCategorizationOfTrials = groups(requireField(synx,
        "residualCategorizationOfTrials"), "residualCategorizationOfTrials");
    s.extrapolationCommands = matrices(requireField(inputs,
        "extrapolationCommands"), "extrapolationCommands");
    s.residualCommands = matrices(requireField(inputs, "residualCommands"),
        "residualCommands");
    const mxArray* emgData = requireField(inputs, "emgData");
    if (!isRealDouble(emgData)) throw Unsupported("emgData is not double");
    s.emgDataFrames = static_cast<int>(dimensions(emgData, 3)[2]);
    const mxArray* expanded = requireField(inputs, "emgDataExpanded");
    if (!hasDimensions(expanded, {static_cast<std::size_t>(p.numTrials),
            static_cast<std::size_t>(p.numMuscles),
            static_cast<std::size_t>(p.numEmgFrames)}))
        throw Unsupported("emgDataExpanded has the wrong size");
    s.emgDataExpanded = mxGetPr(expanded);
    s.numberOfExtrapolationWeights = integer(requireField(inputs,
        "numberOfExtrapolationWeights"), "numberOfExtrapolationWeights");
    if (s.missingEmgChannelGroups.empty()
            || s.synergyCategorizationOfTrials.empty()
            || s.numberOfSynergies < 1)
        throw Unsupported("unsupported synergy extrapolation settings");
}

mtp::Problem readProblem(const mxArray* primaryValues,
    const mxArray* isIncluded, const mxArray* inputs, const mxArray* params)
{
    if (!mxIsStruct(inputs) || mxGetNumberOfElements(inputs) != 1)
        throw Unsupported("inputs is not a struct");
    mtp::Problem p;
    const mxArray* emgTime = requireField(inputs, "emgTime");
    if (!isRealDouble(emgTime) || mxGetNumberOfDimensions(emgTime) != 2)
        throw Unsupported("emgTime is not a matrix");
    p.numTrials = static_cast<int>(mxGetM(emgTime));
    p.numEmgFrames = static_cast<int>(mxGetN(emgTime));
    p.emgTime = mxGetPr(emgTime);
    const mxArray* length = requireField(inputs, "muscleTendonLength");
    if (!isRealDouble(length)) throw Unsupported("bad muscleTendonLength");
    const std::vector<std::size_t> dims = dimensions(length, 3);
    if (dims.size() != 3 || dims[0] != static_cast<std::size_t>(p.numTrials))
        throw Unsupported("muscleTendonLength has the wrong size");
    p.numMuscles = static_cast<int>(dims[1]);
    p.numFrames = static_cast<int>(dims[2]);
    p.muscleTendonLength = mxGetPr(length);
    const mxArray* velocity = requireField(inputs, "muscleTendonVelocity");
    if (!hasDimensions(velocity, dims))
        throw Unsupported("muscleTendonVelocity has the wrong size");
    p.muscleTendonVelocity = mxGetPr(velocity);
    p.numPaddingFrames = integer(requireField(inputs, "numPaddingFrames"),
        "numPaddingFrames");
    if (p.numTrials < 1 || p.numMuscles < 1 || p.numFrames < 1
            || p.numEmgFrames < 3
            || p.numEmgFrames - 2 * p.numPaddingFrames != p.numFrames)
        throw Unsupported("EMG and data frames do not match");
    const mxArray* arms = requireField(inputs, "momentArms");
    if (!isRealDouble(arms)) throw Unsupported("bad momentArms");
    const std::vector<std::size_t> armDims = dimensions(arms, 4);
    p.numCoordinates = static_cast<int>(armDims[1]);
    if (!hasDimensions(arms, {dims[0], armDims[1], dims[1], dims[2]}))
        throw Unsupported("momentArms has the wrong size");
    p.momentArms = mxGetPr(arms);
    const std::vector<std::size_t> momentDims = {dims[0], armDims[1], dims[2]};
    if (const mxArray* v = getField(inputs, "inverseDynamicsMoments"))
        if (hasDimensions(v, momentDims)) p.inverseDynamicsMoments = mxGetPr(v);
    if (const mxArray* v = getField(inputs, "normalizedFiberLength"))
        if (hasDimensions(v, dims)) p.normalizedFiberLength = mxGetPr(v);
    readSplines(requireField(inputs, "emgSplines"), p);
    p.optimalFiberLength = muscleVector(inputs, "optimalFiberLength",
        p.numMuscles);
    p.tendonSlackLength = muscleVector(inputs, "tendonSlackLength",
        p.numMuscles);
    p.pennationAngle = muscleVector(inputs, "pennationAngle", p.numMuscles);
    p.maxIsometricForce = muscleVector(inputs, "maxIsometricForce",
        p.numMuscles);
    p.vMaxFactor = rowVector(requireField(inputs, "vMaxFactor"), "vMaxFactor");
    if (p.vMaxFactor.size != 1
            && p.vMaxFactor.size != static_cast<std::size_t>(p.numMuscles))
        throw Unsupported("vMaxFactor has the wrong size");

    if (!mxIsCell(primaryValues))
        throw Unsupported("primaryValues is not a cell");
    for (std::size_t i = 0; i < mxGetNumberOfElements(primaryValues); ++i)
        p.primaryValues.push_back(rowVector(mxGetCell(primaryValues, i),
            "primaryValues"));
    if (!(mxIsDouble(isIncluded) || mxIsLogical(isIncluded))
            || mxIsComplex(isIncluded))
        throw Unsupported("isIncluded is not numeric");
    for (std::size_t i = 0; i < mxGetNumberOfElements(isIncluded); ++i) {
        const double v = mxIsLogical(isIncluded)
            ? static_cast<double>(mxGetLogicals(isIncluded)[i])
            : mxGetPr(isIncluded)[i];
        if (std::isnan(v)) throw Unsupported("isIncluded is NaN");
        p.isIncluded.push_back(v);
    }
    if (const mxArray* v = getField(inputs, "electromechanicalDelays"))
        p.electromechanicalDelays = rowVector(v, "electromechanicalDelays");

    if (const mxArray* v = getField(inputs, "activationGroups")) {
        p.activationGroups = groups(v, "activationGroups");
        p.hasActivationGroups = true;
    }
    if (const mxArray* v = getField(inputs, "normalizedFiberLengthGroups")) {
        p.normalizedFiberLengthGroups = groups(v,
            "normalizedFiberLengthGroups");
        p.hasNormalizedFiberLengthGroups = true;
    }
    if (const mxArray* v = getField(inputs, "emgParameterGroups")) {
        p.emgParameterGroups = groups(v, "emgParameterGroups");
        p.hasEmgParameterGroups = true;
    }
    readSynergyExtrapolation(inputs, p);
    if (params) {
        if (!mxIsStruct(params) || mxGetNumberOfElements(params) != 1)
            throw Unsupported("params is not a struct");
        readCostTerms(params, p);
    }
    return p;
}

mxArray* toMatlab(const std::vector<double>& values,
    std::vector<std::size_t> dims)
{
    std::vector<mwSize> size(dims.begin(), dims.end());
    mxArray* out = mxCreateNumericArray(size.size(), size.data(),
        mxDOUBLE_CLASS, mxREAL);
    std::copy(values.begin(), values.end(), mxGetPr(out));
    return out;
}

mxArray* modeledToMatlab(const mtp::Problem& p, const mtp::ModeledValues& m,
    bool synx)
{
    const std::size_t nt = p.numTrials, nm = p.numMuscles,
        nf = p.numFrames, nfe = p.numEmgFrames, nc = p.numCoordinates;
    std::vector<const char*> names = {"muscleExcitations",
        "muscleActivations", "normalizedFiberLength",
        "normalizedFiberVelocity", "passiveForce", "muscleJointMoments"};
    if (synx) names.insert(names.begin() + 1, "muscleExcitationsNoTDelay");
    mxArray* out = mxCreateStructMatrix(1, 1, static_cast<int>(names.size()),
        names.data());
    mxSetField(out, 0, "muscleExcitations",
        toMatlab(m.muscleExcitations, {nt, nm, nfe}));
    if (synx)
        mxSetField(out, 0, "muscleExcitationsNoTDelay",
            toMatlab(m.muscleExcitationsNoTDelay, {nt, nm, nfe}));
    mxSetField(out, 0, "muscleActivations",
        toMatlab(m.muscleActivations, {nt, nm, nf}));
    mxSetField(out, 0, "normalizedFiberLength",
        toMatlab(m.normalizedFiberLength, {nt, nm, nf}));
    mxSetField(out, 0, "normalizedFiberVelocity",
        toMatlab(m.normalizedFiberVelocity, {nt, nm, nf}));
    mxSetField(out, 0, "passiveForce", toMatlab(m.passiveForce, {nt, nm, nf}));
    mxSetField(out, 0, "muscleJointMoments",
        toMatlab(m.muscleJointMoments, {nt, nc, nf}));
    return out;
}

enum Status { Ok = 0, NotSupported = 1, BadInput = 2 };

// Every C++ object lives in this function, so the MEX error raised by the
// caller afterwards does not skip destructors.
Status run(int nlhs, mxArray* plhs[], int nrhs, const mxArray* prhs[],
    std::string& message)
{
    try {
        if (nrhs < 5 || !mxIsChar(prhs[0])) {
            message = "Expected (mode, secondaryValues, primaryValues, "
                "isIncluded, inputs[, params])";
            return BadInput;
        }
        const std::string mode = text(prhs[0], "mode");
        const bool needsParams = mode == "cost" || mode == "parse";
        if (needsParams && nrhs < 6) {
            message = "params is required";
            return BadInput;
        }
        const mxArray* x = prhs[1];
        if (!isRealDouble(x) || mxGetNumberOfDimensions(x) != 2
                || (mxGetM(x) != 1 && mxGetNumberOfElements(x) > 1))
            throw Unsupported("secondaryValues is not a double row vector");
        const double* values = mxGetPr(x);
        const std::size_t count = mxGetNumberOfElements(x);
        const mtp::Problem problem = readProblem(prhs[2], prhs[3], prhs[4],
            needsParams ? prhs[5] : nullptr);
        if (mode == "cost") {
            plhs[0] = mxCreateDoubleScalar(
                mtp::calcCost(problem, values, count));
        } else if (mode == "constraints") {
            const std::vector<double> c =
                mtp::calcConstraints(problem, values, count);
            plhs[0] = toMatlab(c, {1, c.size()});
            if (nlhs > 1) plhs[1] = mxCreateDoubleMatrix(0, 0, mxREAL);
        } else if (mode == "modeled") {
            const mtp::Values v = mtp::makeValues(problem, values, count);
            mtp::ModeledValues modeled;
            mtp::calcModeledValues(problem, v, modeled);
            mtp::ModeledValues synx;
            if (problem.hasSynergyExtrapolation)
                mtp::calcSynXModeledValues(problem, v, synx);
            plhs[0] = modeledToMatlab(problem, modeled, false);
            if (nlhs > 1)
                plhs[1] = problem.hasSynergyExtrapolation
                    ? modeledToMatlab(problem, synx, true)
                    : mxCreateDoubleMatrix(0, 0, mxREAL);
        } else if (mode == "parse") {
            plhs[0] = mxCreateDoubleScalar(
                static_cast<double>(problem.costTerms.size()));
        } else {
            message = "Unknown mode " + mode;
            return BadInput;
        }
        return Ok;
    } catch (const Unsupported& e) {
        message = e.what();
        return NotSupported;
    } catch (const std::exception& e) {
        message = e.what();
        return BadInput;
    }
}

} // namespace

void mexFunction(int nlhs, mxArray* plhs[], int nrhs, const mxArray* prhs[])
{
    // static: the MEX error below does not run destructors
    static std::string message;
    message.clear();
    const Status status = run(nlhs, plhs, nrhs, prhs, message);
    if (status == NotSupported) {
        mexErrMsgIdAndTxt("nmsm:mtpMex:unsupported", "%s", message.c_str());
    } else if (status == BadInput) {
        mexErrMsgIdAndTxt("nmsm:mtpMex:input", "%s", message.c_str());
    }
}
