% This function is part of the NMSM Pipeline, see file for full license.
%
% CasADi-safe (2-D only) equivalent of calcMuscleExcitationsSynX.m for the
% PCA matrix factorization method. CasADi SX does not support N-D arrays,
% so the 3-D reshapes and permutes of the original are replaced by
% explicit per-trial, per-muscle columns.
%
% The synergy commands (inputs.extrapolationCommands and
% inputs.residualCommands, from the PCA done once while parsing the
% settings) are constants, so the excitations are linear in the synergy
% weights. The original builds a spline of these excitations at every
% evaluation; a not-a-knot spline's coefficients are linear in its data,
% so here they are constants.synxSplineMatrices times the data.
%
% Returns, in the [numEmgFrames x numTrials*numMuscles] layout of
% calcCasadiMtpModeledValues (column (trial - 1) * numMuscles + muscle):
%   muscleExcitations          time-delayed excitations
%   muscleExcitationsNoTDelay  excitations before the time delay
%
% (struct, struct, struct) -> (Array of number, Array of number)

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

function [muscleExcitations, muscleExcitationsNoTDelay] = ...
    calcCasadiMuscleExcitationsSynX(values, inputs, constants)
synergyExtrapolation = inputs.synergyExtrapolation;
if ~strcmpi(synergyExtrapolation.matrixFactorizationMethod, 'PCA')
    error(['MTP: use_casadi supports synergy extrapolation with the ' ...
        'PCA matrix factorization method only.'])
end
numTrials = constants.numTrials;
numMuscles = constants.numMuscles;
emgDataExpanded = round(inputs.emgDataExpanded, 4);
extrapolationWeights = values.synergyWeights( ...
    1 : inputs.numberOfExtrapolationWeights);
residualWeights = values.synergyWeights( ...
    inputs.numberOfExtrapolationWeights + 1 : end);

unmeasuredExcitations = getUnmeasuredMuscleExcitations( ...
    synergyExtrapolation, inputs.extrapolationCommands, ...
    extrapolationWeights, constants);
residualExcitations = getResidualMuscleExcitations( ...
    synergyExtrapolation, inputs.residualCommands, residualWeights);
[baseChannels, residualChannels] = mapChannelsToMuscles( ...
    synergyExtrapolation, inputs.normalizedFiberLengthGroups, numMuscles);

excitationColumns = cell(1, numTrials * numMuscles);
noDelayColumns = cell(1, numTrials * numMuscles);
for trial = 1 : numTrials
    trialRows = (trial - 1) * constants.numEmgFrames + ...
        (1 : constants.numEmgFrames);
    for muscle = 1 : numMuscles
        column = (trial - 1) * numMuscles + muscle;
        if baseChannels(muscle) > 0
            excitation = unmeasuredExcitations{trial, ...
                baseChannels(muscle)};
        else
            excitation = reshape(emgDataExpanded(trial, muscle, :), [], 1);
        end
        % Scale factors are applied before the residual is added, as in
        % calcMuscleExcitationsSynX
        excitation = excitation .* values.emgScaleFactors(muscle);
        if residualChannels(muscle) > 0
            excitation = excitation + residualExcitations{ ...
                residualChannels(muscle)}(trialRows);
        end
        noDelayColumns{column} = excitation;
        excitationColumns{column} = delayExcitation(excitation, ...
            values.electromechanicalDelays, trial, muscle, constants);
    end
end
muscleExcitations = horzcat(excitationColumns{:});
muscleExcitationsNoTDelay = horzcat(noDelayColumns{:});
% Same optional saturation as calcMuscleExcitationsSynX, on the delayed
% excitations only
if valueOrAlternate(synergyExtrapolation, "useExcitationSaturation", false)
    muscleExcitations = saturateMuscleExcitations(muscleExcitations, ...
        valueOrAlternate(synergyExtrapolation, ...
        "excitationSaturationSharpness", 600));
end
end

% Unmeasured excitations of each trial for each missing EMG channel,
% unmeasured{trial, channel}: commands * weights + offset. With trial
% categorization (the only one calcMuscleExcitationsSynX accepts when there
% is more than one trial) category i is trial i.
function unmeasured = getUnmeasuredMuscleExcitations( ...
    synergyExtrapolation, extrapolationCommands, extrapolationWeights, ...
    constants)
numSynergies = synergyExtrapolation.numberOfSynergies;
categories = synergyExtrapolation.synergyCategorizationOfTrials;
numChannels = numel(synergyExtrapolation.missingEmgChannelGroups);
weightsPerChannel = (numSynergies + 1) * numel(categories);
unmeasured = cell(constants.numTrials, numChannels);
for channel = 1 : numChannels
    channelWeights = extrapolationWeights((channel - 1) * ...
        weightsPerChannel + (1 : weightsPerChannel));
    for i = 1 : numel(categories)
        first = (i - 1) * (numSynergies + 1);
        weights = channelWeights(first + (1 : numSynergies));
        offset = channelWeights(first + numSynergies + 1);
        signal = extrapolationCommands{i} * reshape(weights, numel(weights), 1) + ...
            offset;
        trials = categories{i};
        for position = 1 : numel(trials)
            unmeasured{trials(position), channel} = signal( ...
                (position - 1) * constants.numEmgFrames + ...
                (1 : constants.numEmgFrames));
        end
    end
end
end

% Residual excitation of each measured EMG channel, stacked over the
% residual categories in order, as getResidualMuscleExcitation stacks them
function residual = getResidualMuscleExcitations(synergyExtrapolation, ...
    residualCommands, residualWeights)
numSynergies = synergyExtrapolation.numberOfSynergies;
numChannels = numel(synergyExtrapolation.currentEmgChannelGroups);
numCategories = numel(synergyExtrapolation.residualCategorizationOfTrials);
residual = cell(1, numChannels);
for channel = 1 : numChannels
    blocks = cell(numCategories, 1);
    for i = 1 : numCategories
        first = (numSynergies + 1) * (channel - 1) + ...
            (numSynergies + 1) * numChannels * (i - 1);
        weights = residualWeights(first + (1 : numSynergies));
        offset = residualWeights(first + numSynergies + 1);
        blocks{i} = residualCommands{i} * reshape(weights, numel(weights), 1) + offset;
    end
    residual{channel} = vertcat(blocks{:});
end
end

% For each muscle, the missing channel whose extrapolated excitation
% replaces its EMG and the measured channel whose residual it gets (0 for
% none). Later groups overwrite earlier ones, as in updateEmgSignals and
% distributeResidualExcitations.
function [baseChannels, residualChannels] = mapChannelsToMuscles( ...
    synergyExtrapolation, normalizedFiberLengthGroups, numMuscles)
baseChannels = zeros(1, numMuscles);
lowestIndex = min(cell2mat(normalizedFiberLengthGroups)) - 1;
for i = 1 : numel(synergyExtrapolation.missingEmgChannelGroups)
    group = synergyExtrapolation.missingEmgChannelGroups{i};
    baseChannels(group(1, :) - lowestIndex) = i;
end
residualChannels = zeros(1, numMuscles);
for i = 1 : numel(synergyExtrapolation.currentEmgChannelGroups)
    group = synergyExtrapolation.currentEmgChannelGroups{i};
    residualChannels(group(1, :)) = i;
end
end

% Splines every fourth sample of the excitation, as createEmgSignals does,
% and evaluates it at the delayed times
function delayed = delayExcitation(excitation, electromechanicalDelays, ...
    trial, muscle, constants)
samples = excitation(constants.synxSampleFrames);
splineMatrices = constants.synxSplineMatrices{trial};
coefficients = [];
for order = 1 : numel(splineMatrices)
    coefficients = [coefficients, splineMatrices{order} * samples]; %#ok<AGROW>
end
delayed = calcCasadiDelayedSpline(coefficients, ...
    constants.synxBreaks{trial}, constants.synxTables{trial, muscle}, ...
    constants.interpolationTimes{trial}, ...
    getDelayShift(electromechanicalDelays, muscle));
end

function shift = getDelayShift(electromechanicalDelays, muscle)
if numel(electromechanicalDelays) == 1
    shift = electromechanicalDelays / 10;
else
    shift = electromechanicalDelays(muscle) / 10;
end
end
