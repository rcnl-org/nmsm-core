% This function is part of the NMSM Pipeline, see file for full license.
%
% CasADi-safe (2-D only) equivalent of calcMtpModeledValues.m and, when
% synergy extrapolation is enabled, calcMtpSynXModeledValues.m. Both share
% the fiber-length stage, which is built once.
%
% CasADi SX does not support N-D arrays, so every per-trial, per-muscle
% signal is a 2-D matrix [numFrames x numTrials*numMuscles] with column
% (trial - 1) * numMuscles + muscle. Joint moments are
% [numFrames x numTrials*numJoints] with column (trial - 1) * numJoints +
% joint. Excitations have the padded EMG frames, everything else the
% unpadded frames, as in the originals.
%
% Fiber lengths and velocities depend on the design variables here (the
% optimal fiber length and tendon slack length scale factors), so unlike
% NCP's calcCasadiMuscleJointMoments the force curves are part of the
% graph.
%
% (struct, struct, struct) -> (struct, struct)
% returns the modeled values without and with synergy extrapolation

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

function [modeledValues, synxModeledValues] = ...
    calcCasadiMtpModeledValues(values, inputs, constants)
fiberValues = calcFiberValues(values, inputs, constants);
modeledValues = fiberValues;
modeledValues.muscleExcitations = calcDelayedEmgExcitations(values, ...
    constants);
modeledValues = addActivationsAndMoments(modeledValues, values, ...
    inputs, constants);
synxModeledValues = struct();
if constants.isSynX
    synxModeledValues = fiberValues;
    [synxModeledValues.muscleExcitations, ...
        synxModeledValues.muscleExcitationsNoTDelay] = ...
        calcCasadiMuscleExcitationsSynX(values, inputs, constants);
    synxModeledValues = addActivationsAndMoments(synxModeledValues, ...
        values, inputs, constants);
end
end

% Normalized fiber lengths and velocities (Meyer 2017 equations 2 and 3),
% passive force, and the force-length and force-velocity multipliers the
% joint moments use
function fiberValues = calcFiberValues(values, inputs, constants)
muscles = constants.muscleOfColumn;
numFrames = constants.numFrames;
optimalFiberLength = reshape(inputs.optimalFiberLength, 1, []);
tendonSlackLength = reshape(inputs.tendonSlackLength, 1, []);
cosPennation = cos(reshape(inputs.pennationAngle, 1, []));
scaledOptimalFiberLength = optimalFiberLength .* ...
    values.optimalFiberLengthScaleFactors;
scaledTendonSlackLength = tendonSlackLength .* ...
    values.tendonSlackLengthScaleFactors;
lengthDenominator = scaledOptimalFiberLength .* cosPennation;
velocityDenominator = inputs.vMaxFactor .* scaledOptimalFiberLength .* ...
    cosPennation;
fiberValues.normalizedFiberLength = (constants.muscleTendonLength - ...
    repmat(scaledTendonSlackLength(muscles), numFrames, 1)) ./ ...
    repmat(lengthDenominator(muscles), numFrames, 1);
fiberValues.normalizedFiberVelocity = constants.muscleTendonVelocity ./ ...
    repmat(velocityDenominator(muscles), numFrames, 1);
maxForceCosPennation = reshape(inputs.maxIsometricForce, 1, []) .* ...
    cosPennation;
fiberValues.passiveForceMultiplier = passiveForceLengthCurve( ...
    fiberValues.normalizedFiberLength);
fiberValues.passiveForce = repmat(maxForceCosPennation(muscles), ...
    numFrames, 1) .* fiberValues.passiveForceMultiplier;
fiberValues.activeForceMultiplier = activeForceLengthCurve( ...
    fiberValues.normalizedFiberLength);
fiberValues.velocityForceMultiplier = forceVelocityCurve( ...
    fiberValues.normalizedFiberVelocity);
end

% calcMuscleExcitations: the processed EMG delayed by the
% electromechanical delay and scaled
function excitations = calcDelayedEmgExcitations(values, constants)
columns = cell(1, constants.numTrials * constants.numMuscles);
for trial = 1 : constants.numTrials
    for muscle = 1 : constants.numMuscles
        if numel(values.electromechanicalDelays) == 1
            shift = values.electromechanicalDelays / 10;
        else
            shift = values.electromechanicalDelays(muscle) / 10;
        end
        delayedEmg = calcCasadiDelayedSpline( ...
            constants.emgCoefficients{trial, muscle}, ...
            constants.emgBreaks{trial, muscle}, ...
            constants.emgTables{trial, muscle}, ...
            constants.interpolationTimes{trial}, shift);
        columns{(trial - 1) * constants.numMuscles + muscle} = ...
            delayedEmg .* values.emgScaleFactors(muscle);
    end
end
excitations = horzcat(columns{:});
end

function modeledValues = addActivationsAndMoments(modeledValues, values, ...
    inputs, constants)
neuralActivations = calcNeuralActivations2d( ...
    modeledValues.muscleExcitations, values.activationTimeConstants, ...
    constants);
modeledValues.muscleActivations = calcMuscleActivations2d( ...
    neuralActivations, values.activationNonlinearityConstants, constants);
modeledValues.muscleJointMoments = calcMuscleJointMoments2d( ...
    modeledValues, inputs, constants);
end

% calcNeuralActivations: Meyer 2017 equations 5 to 7, one frame at a time
function neuralActivations = calcNeuralActivations2d(excitations, ...
    activationTimeConstants, constants)
muscles = constants.muscleOfColumn;
activationTimeConstants = activationTimeConstants / 100;
deactivationTimeConstants = 4 * activationTimeConstants;
inverseDeactivationTimeConstants = 1 ./ deactivationTimeConstants;
differenceOfTimeConstants = (1 ./ activationTimeConstants) - ...
    inverseDeactivationTimeConstants;
inverseDeactivationTimeConstants = inverseDeactivationTimeConstants( ...
    muscles);
differenceOfTimeConstants = differenceOfTimeConstants(muscles);
twiceTimeInterval = 2 * constants.timeIntervalOfColumn;
numEmgFrames = constants.numEmgFrames;
frames = cell(numEmgFrames, 1);
frames{1} = zeros(1, numel(muscles));
frames{2} = zeros(1, numel(muscles));
for j = 3 : numEmgFrames
    excitation = excitations(j, :);
    finiteDifferenceTimeConstants = twiceTimeInterval .* ...
        (differenceOfTimeConstants .* excitation + ...
        inverseDeactivationTimeConstants);
    finiteDifferenceDenominator = finiteDifferenceTimeConstants + 3;
    finiteDifferenceNumerator = finiteDifferenceTimeConstants .* ...
        excitation + 4 * frames{j - 1} - frames{j - 2};
    frames{j} = finiteDifferenceNumerator ./ finiteDifferenceDenominator;
end
neuralActivations = vertcat(frames{constants.numPaddingFrames + 1 : ...
    numEmgFrames - constants.numPaddingFrames});
% Remove negative neural activations
if isa(neuralActivations, 'casadi.SX')
    neuralActivations = fmax(neuralActivations, 0);
else
    neuralActivations = max(neuralActivations, 0);
end
end

% calcMuscleActivations: Meyer 2017 equation 8
function muscleActivations = calcMuscleActivations2d(neuralActivations, ...
    activationNonlinearity, constants)
g = [29.280183270562596 4.107869238218326 1.000004740962477 ...
    -7.623282868703527 17.227022969058535 0.884220539986325];
expandedActivationNonlinearity = repmat(activationNonlinearity( ...
    constants.muscleOfColumn), size(neuralActivations, 1), 1);
denominator = g(1) * (neuralActivations + g(6)) .^ g(5) + g(2);
bracketed = (g(4) ./ denominator) + g(3);
muscleActivations = (1 - expandedActivationNonlinearity) .* ...
    neuralActivations + expandedActivationNonlinearity .* bracketed;
end

% calcMuscleJointMoments
function muscleJointMoments = calcMuscleJointMoments2d(modeledValues, ...
    inputs, constants)
numMuscles = constants.numMuscles;
numFrames = constants.numFrames;
maxIsometricForce = repmat(reshape(inputs.maxIsometricForce, 1, []), ...
    numFrames, 1);
cosPennation = repmat(cos(reshape(inputs.pennationAngle, 1, [])), ...
    numFrames, 1);
forceMultiplier = modeledValues.muscleActivations .* ...
    modeledValues.activeForceMultiplier .* ...
    modeledValues.velocityForceMultiplier + ...
    modeledValues.passiveForceMultiplier;
columns = cell(1, constants.numTrials * constants.numJoints);
for trial = 1 : constants.numTrials
    trialForceMultiplier = forceMultiplier(:, (trial - 1) * numMuscles + ...
        (1 : numMuscles));
    for joint = 1 : constants.numJoints
        moments = constants.momentArms{trial, joint} .* ...
            maxIsometricForce .* trialForceMultiplier .* cosPennation;
        columns{(trial - 1) * constants.numJoints + joint} = ...
            sum(moments, 2);
    end
end
muscleJointMoments = horzcat(columns{:});
end
