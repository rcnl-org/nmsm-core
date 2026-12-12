% This function is part of the NMSM Pipeline, see file for full license.
%
% Describes how calcMuscleExcitationsSynX (PCA matrix factorization) forms
% the undelayed excitation of each (trial, muscle) column from the synergy
% weights, for calcCasadiSynXUndelayedExcitation:
%
%   excitation = (base * scale factor) + residual
%   base       = baseCommands * weights + offset   (muscle with missing EMG)
%              = emg                               (measured muscle)
%   residual   = residualCommands * weights + offset, or none
%
% recipes(column), column (trial - 1) * numMuscles + muscle:
%   baseCommands            [numEmgFrames x numSynergies] rows of the
%                           trial in inputs.extrapolationCommands, or []
%   baseWeightIndices       indices of the base weights and offset in the
%                           synergy weights, or []
%   emg                     [numEmgFrames x 1] processed EMG
%   residualCommands        [numEmgFrames x numSynergies] rows of the
%                           trial in inputs.residualCommands, or []
%   residualWeightIndices   indices of the residual weights and offset in
%                           the synergy weights, or []
%
% The synergy commands come from the PCA done once while parsing the
% settings, so they are constants and the excitation is linear in the
% weights for a given scale factor.
%
% (struct, struct) -> (Array of struct)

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

function recipes = makeCasadiSynXColumnRecipes(inputs, constants)
synergyExtrapolation = inputs.synergyExtrapolation;
if ~strcmpi(synergyExtrapolation.matrixFactorizationMethod, 'PCA')
    error(['MTP: use_casadi supports synergy extrapolation with the ' ...
        'PCA matrix factorization method only.'])
end
numMuscles = constants.numMuscles;
numEmgFrames = constants.numEmgFrames;
emgDataExpanded = round(inputs.emgDataExpanded, 4);
[baseChannels, residualChannels] = mapChannelsToMuscles( ...
    synergyExtrapolation, inputs.normalizedFiberLengthGroups, numMuscles);
recipes = repmat(struct('baseCommands', [], 'baseWeightIndices', [], ...
    'emg', [], 'residualCommands', [], 'residualWeightIndices', []), ...
    1, constants.numTrials * numMuscles);
for trial = 1 : constants.numTrials
    [baseCommands, baseWeightIndices] = getBaseCommands( ...
        synergyExtrapolation, inputs.extrapolationCommands, trial, ...
        numEmgFrames);
    [residualCommands, residualWeightIndices] = getResidualCommands( ...
        synergyExtrapolation, inputs.residualCommands, trial, ...
        numEmgFrames, inputs.numberOfExtrapolationWeights);
    for muscle = 1 : numMuscles
        recipe = recipes((trial - 1) * numMuscles + muscle);
        recipe.emg = reshape(emgDataExpanded(trial, muscle, :), [], 1);
        if baseChannels(muscle) > 0
            recipe.baseCommands = baseCommands;
            recipe.baseWeightIndices = baseWeightIndices( ...
                baseChannels(muscle), :);
        end
        if residualChannels(muscle) > 0
            recipe.residualCommands = residualCommands;
            recipe.residualWeightIndices = residualWeightIndices( ...
                residualChannels(muscle), :);
        end
        recipes((trial - 1) * numMuscles + muscle) = recipe;
    end
end
end

% The trial's rows of the extrapolation commands and, for each missing
% EMG channel (row), the indices of its weights and offset for the trial's
% category. With trial categorization (the only one
% calcMuscleExcitationsSynX accepts when there is more than one trial)
% category i is trial i.
function [commands, weightIndices] = getBaseCommands( ...
    synergyExtrapolation, extrapolationCommands, trial, numEmgFrames)
numSynergies = synergyExtrapolation.numberOfSynergies;
categories = synergyExtrapolation.synergyCategorizationOfTrials;
numChannels = numel(synergyExtrapolation.missingEmgChannelGroups);
weightsPerChannel = (numSynergies + 1) * numel(categories);
category = find(cellfun(@(trials) any(trials == trial), categories), 1);
position = find(categories{category} == trial, 1);
commands = extrapolationCommands{category}((position - 1) * ...
    numEmgFrames + (1 : numEmgFrames), :);
weightIndices = (0 : numChannels - 1)' * weightsPerChannel + ...
    (category - 1) * (numSynergies + 1) + (1 : numSynergies + 1);
end

% The trial's rows of the residual commands, stacked over the residual
% categories in order as getResidualMuscleExcitation stacks them, and for
% each measured EMG channel (row) the indices of its weights and offset
% for the category those rows belong to
function [commands, weightIndices] = getResidualCommands( ...
    synergyExtrapolation, residualCommands, trial, numEmgFrames, ...
    numExtrapolationWeights)
numSynergies = synergyExtrapolation.numberOfSynergies;
numChannels = numel(synergyExtrapolation.currentEmgChannelGroups);
categoryEnds = cumsum(cellfun(@(c) size(c, 1), residualCommands));
trialRows = (trial - 1) * numEmgFrames + (1 : numEmgFrames);
category = find(trialRows(1) <= categoryEnds, 1);
if trialRows(end) > categoryEnds(category)
    error(['MTP: use_casadi requires each trial''s residual synergy ' ...
        'commands to belong to a single residual category.'])
end
categoryStart = categoryEnds(category) - size( ...
    residualCommands{category}, 1);
commands = residualCommands{category}(trialRows - categoryStart, :);
weightIndices = numExtrapolationWeights + (numSynergies + 1) * ...
    ((0 : numChannels - 1)' + numChannels * (category - 1)) + ...
    (1 : numSynergies + 1);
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
