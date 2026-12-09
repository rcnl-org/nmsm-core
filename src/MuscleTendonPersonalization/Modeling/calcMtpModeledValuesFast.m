% This function is part of the NMSM Pipeline, see file for full license.
%
% Computes the MTP modeled values for the cost function, with or without
% synergy extrapolation, using the values precomputed by
% prepareMtpFastEvaluation. It gives the same values as calcMtpModeledValues
% and calcMtpSynXModeledValues (bit for bit), with these differences in how
% they are computed:
%   - EMG splines are evaluated for all muscles of a trial at once
%   - SynX EMG splines are refit for all muscles of a trial at once
%     (fitStackedEmgSplines)
%   - fiber lengths, velocities and force curves are computed once and
%     shared by the models with and without SynX
%   - each stage keeps the result of its last evaluation and reuses it when
%     the design variables it depends on have not changed. Finite
%     differences change one design variable at a time, so most stages
%     are reused.
% The caches are persistent, so each parallel worker has its own. They are
% reset whenever inputs.mtpFast.token changes (a new optimization round).
%
% (struct, struct, logical) -> (struct)
% returns the modeled values, with synergy extrapolation if isSynx

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Robert Salati                                                %
%                                                                         %
% Licensed under the Apache License, Version 2.0 (the "License");         %
% you may not use this file except in compliance with the License.        %
% You may obtain a copy of the License at                                 %
% http://www.apache.org/licenses/LICENSE-2.0.                             %
%                                                                         %
% Unless required by applicable law or agreed to in writing, software     %
% distributed under the License is distributed on an "AS IS" BASIS,       %
% WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or         %
% implied. See the License for the specific language governing            %
% permissions and limitations under the License.                          %
% ----------------------------------------------------------------------- %

function modeledValues = calcMtpModeledValuesFast(values, inputs, isSynx, ...
    needsMoments)
if nargin < 4
    needsMoments = true;
end
persistent cache
fast = inputs.mtpFast;
if isempty(cache) || cache.token ~= fast.token
    cache = struct("token", fast.token);
end
if isSynx
    prefix = "synx";
else
    prefix = "measured";
end

% Excitations
if isSynx
    key = makeKey(values.electromechanicalDelays, values.emgScaleFactors, ...
        values.synergyWeights);
    [cache, excitations] = getStage(cache, prefix + "Excitations", key, ...
        @() calcSynxExcitations(values, inputs));
    modeledValues.muscleExcitations = excitations{1};
    modeledValues.muscleExcitationsNoTDelay = excitations{2};
else
    delayKey = makeKey(values.electromechanicalDelays);
    [cache, timeDelayedEmg] = getStage(cache, "timeDelayedEmg", ...
        delayKey, @() evaluateStackedEmgSplines(fast.stackedEmgSplines, ...
        fast.interpTimes, values.electromechanicalDelays / 10));
    key = makeKey(values.electromechanicalDelays, values.emgScaleFactors);
    [cache, modeledValues.muscleExcitations] = getStage(cache, ...
        prefix + "Excitations", key, ...
        @() timeDelayedEmg .* values.emgScaleFactors);
end

% Activations
key = [key; makeKey(values.activationTimeConstants)];
[cache, neuralActivations] = getStage(cache, prefix + "Neural", key, ...
    @() calcNeuralActivationsFast(modeledValues.muscleExcitations, ...
    values.activationTimeConstants, fast.trialSpecificTimeInterval, ...
    size(inputs.emgTime, 2), inputs.numPaddingFrames));
activationKey = [key; makeKey(values.activationNonlinearityConstants)];
[cache, modeledValues.muscleActivations] = getStage(cache, ...
    prefix + "Activations", activationKey, @() calcMuscleActivations( ...
    neuralActivations, values.activationNonlinearityConstants));

% Fiber lengths, velocities and force curves (shared with and without SynX)
fiberKey = makeKey(values.optimalFiberLengthScaleFactors, ...
    values.tendonSlackLengthScaleFactors);
[cache, fiber] = getStage(cache, "fiber", fiberKey, ...
    @() calcFiberStage(values, inputs));
modeledValues.normalizedFiberLength = fiber.normalizedFiberLength;
modeledValues.normalizedFiberVelocity = fiber.normalizedFiberVelocity;
modeledValues.passiveForce = fiber.passiveForce;

% Joint moments
if needsMoments
    [cache, modeledValues.muscleJointMoments] = getStage(cache, ...
        prefix + "Moments", [activationKey; fiberKey], ...
        @() calcMomentsFast(modeledValues.muscleActivations, fiber, fast));
else
    modeledValues.muscleJointMoments = [];
end
end

% Bit pattern of the design variables, so that a cache is reused only for
% exactly the same values (isequal would treat 0 and -0 as equal)
function key = makeKey(varargin)
for i = 1 : nargin
    varargin{i} = varargin{i}(:);
end
key = typecast(vertcat(varargin{:}), "uint64");
end

function [cache, value] = getStage(cache, name, key, compute)
if isfield(cache, name) && isequal(cache.(name).key, key)
    value = cache.(name).value;
else
    value = compute();
    cache.(name) = struct("key", key, "value", {value});
end
end

function excitations = calcSynxExcitations(values, inputs)
[muscleExcitations, muscleExcitationsNoTDelay] = ...
    calcMuscleExcitationsSynX(inputs, values.electromechanicalDelays, ...
    values.emgScaleFactors, values.synergyWeights, ...
    inputs.synergyExtrapolation, inputs.mtpFast);
excitations = {muscleExcitations, muscleExcitationsNoTDelay};
end

% Same operations as calcNeuralActivations: the terms that do not depend on
% earlier activations are computed for all frames at once, and the
% recursion runs over the columns of a 2D (trial and muscle) x frame array.
function neuralActivations = calcNeuralActivationsFast(muscleExcitation, ...
    activationTimeConstants, trialSpecificTimeInterval, numTimePoints, ...
    numPaddingFrames)
activationTimeConstants = activationTimeConstants / 100;
deactivationTimeConstants = 4 * activationTimeConstants;
inverseDeactivationTimeConstants = 1 ./ deactivationTimeConstants;
differenceOfTimeConstants = (1 ./ activationTimeConstants) - ...
    inverseDeactivationTimeConstants;
finiteDifferenceTimeConstants = 2 * trialSpecificTimeInterval .* ...
    (differenceOfTimeConstants .* muscleExcitation + ...
    inverseDeactivationTimeConstants);
dataSize = size(muscleExcitation);
numFrames = dataSize(3);
denominator = reshape(finiteDifferenceTimeConstants + 3, [], numFrames);
excitationTerm = reshape(finiteDifferenceTimeConstants .* ...
    muscleExcitation, [], numFrames);
activations = zeros(size(denominator));
for j = 3 : numFrames
    activations(:, j) = (excitationTerm(:, j) + 4 * activations(:, j - 1) ...
        - activations(:, j - 2)) ./ denominator(:, j);
end
neuralActivations = reshape(activations, dataSize);
neuralActivations = neuralActivations(:, :, numPaddingFrames + ...
    1 : numTimePoints - numPaddingFrames);
neuralActivations(neuralActivations < 0) = 0;
end

function fiber = calcFiberStage(values, inputs)
[fiber.normalizedFiberLength, fiber.normalizedFiberVelocity] = ...
    calcNormalizedMuscleFiberLengthsAndVelocities(inputs, ...
    values.optimalFiberLengthScaleFactors, ...
    values.tendonSlackLengthScaleFactors);
fiber.activeForce = activeForceLengthCurve(fiber.normalizedFiberLength);
fiber.velocityForce = forceVelocityCurve(fiber.normalizedFiberVelocity);
fiber.normalizedPassiveForce = passiveForceLengthCurve( ...
    fiber.normalizedFiberLength);
% Same as calcPassiveForceLengthCurve
fiber.passiveForce = inputs.mtpFast.maxForceTimesCosPennation .* ...
    fiber.normalizedPassiveForce;
end

% Same operations as calcMuscleJointMoments, without building the expanded
% copies of each array (reshape gives the same singleton layout)
function moments = calcMomentsFast(muscleActivations, fiber, fast)
dataSize = size(muscleActivations);
muscleForce = reshape(muscleActivations .* fiber.activeForce .* ...
    fiber.velocityForce + fiber.normalizedPassiveForce, ...
    dataSize(1), 1, dataSize(2), []);
moments = fast.momentArmsTimesMaxForce .* muscleForce .* ...
    fast.expandedCosPennationAngle;
moments = permute(sum(moments, 3), [1 2 4 3]);
end
