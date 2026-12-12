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
% stageValues (optional) supplies the muscle activations and joint moments
% instead of building them, as prepareMtpCasadiMappedDerivatives does when
% they come from per-column Functions (makeCasadiMtpColumnFunctions):
% fields muscleActivations and muscleJointMoments and, with synergy
% extrapolation, synxMuscleActivations, synxMuscleJointMoments and
% synxMuscleExcitationsNoTDelay. muscleExcitations is not returned then;
% no cost term uses it.
%
% (struct, struct, struct, struct) -> (struct, struct)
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
    calcCasadiMtpModeledValues(values, inputs, constants, stageValues)
if nargin < 4
    stageValues = struct();
end
fiberValues = calcCasadiMtpFiberValues(values, inputs, constants);
maxForceCosPennation = reshape(inputs.maxIsometricForce, 1, []) .* ...
    cos(reshape(inputs.pennationAngle, 1, []));
fiberValues.passiveForce = repmat(maxForceCosPennation( ...
    constants.muscleOfColumn), constants.numFrames, 1) .* ...
    fiberValues.passiveForceMultiplier;
modeledValues = fiberValues;
if isfield(stageValues, "muscleActivations")
    modeledValues.muscleActivations = stageValues.muscleActivations;
    modeledValues.muscleJointMoments = stageValues.muscleJointMoments;
else
    modeledValues.muscleExcitations = calcDelayedEmgExcitations( ...
        values, constants);
    modeledValues = addActivationsAndMoments(modeledValues, values, ...
        inputs, constants);
end
synxModeledValues = struct();
if constants.isSynX
    synxModeledValues = fiberValues;
    if isfield(stageValues, "synxMuscleActivations")
        synxModeledValues.muscleExcitationsNoTDelay = ...
            stageValues.synxMuscleExcitationsNoTDelay;
        synxModeledValues.muscleActivations = ...
            stageValues.synxMuscleActivations;
        synxModeledValues.muscleJointMoments = ...
            stageValues.synxMuscleJointMoments;
    else
        [synxModeledValues.muscleExcitations, ...
            synxModeledValues.muscleExcitationsNoTDelay] = ...
            calcCasadiMuscleExcitationsSynX(values, inputs, constants);
        synxModeledValues = addActivationsAndMoments( ...
            synxModeledValues, values, inputs, constants);
    end
end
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
modeledValues.muscleActivations = calcCasadiMtpActivations( ...
    modeledValues.muscleExcitations, values.activationTimeConstants, ...
    values.activationNonlinearityConstants, constants);
modeledValues.muscleJointMoments = calcMuscleJointMoments2d( ...
    modeledValues, inputs, constants);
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
