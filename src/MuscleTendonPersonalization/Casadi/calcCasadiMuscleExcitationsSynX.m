% This function is part of the NMSM Pipeline, see file for full license.
%
% CasADi-safe (2-D only) equivalent of calcMuscleExcitationsSynX.m for the
% PCA matrix factorization method. CasADi SX does not support N-D arrays,
% so the 3-D reshapes and permutes of the original are replaced by
% explicit per-trial, per-muscle columns, each formed as
% makeCasadiSynXColumnRecipes describes.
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
% includeDelay (optional, default true): false skips the delay (and the
% saturation) and returns muscleExcitations empty.
%
% (struct, struct, struct, logical) -> (Array of number, Array of number)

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
    calcCasadiMuscleExcitationsSynX(values, inputs, constants, ...
    includeDelay)
if nargin < 4
    includeDelay = true;
end
recipes = makeCasadiSynXColumnRecipes(inputs, constants);
weights = values.synergyWeights;
numColumns = constants.numTrials * constants.numMuscles;
excitationColumns = cell(1, numColumns);
noDelayColumns = cell(1, numColumns);
for column = 1 : numColumns
    trial = constants.trialOfColumn(column);
    muscle = constants.muscleOfColumn(column);
    recipe = recipes(column);
    excitation = calcCasadiSynXUndelayedExcitation( ...
        recipe.baseCommands, weights(recipe.baseWeightIndices), ...
        recipe.emg, values.emgScaleFactors(muscle), ...
        recipe.residualCommands, weights(recipe.residualWeightIndices));
    noDelayColumns{column} = excitation;
    if includeDelay
        excitationColumns{column} = calcCasadiDelayedSynXSamples( ...
            excitation(constants.synxSampleFrames), ...
            constants.synxSplineMatrices{trial}, ...
            constants.synxBreaks{trial}, ...
            constants.synxTables{trial, muscle}, ...
            constants.interpolationTimes{trial}, ...
            getDelayShift(values.electromechanicalDelays, muscle));
    end
end
muscleExcitations = horzcat(excitationColumns{:});
muscleExcitationsNoTDelay = horzcat(noDelayColumns{:});
if ~includeDelay
    return
end
% Same optional saturation as calcMuscleExcitationsSynX, on the delayed
% excitations only
synergyExtrapolation = inputs.synergyExtrapolation;
if valueOrAlternate(synergyExtrapolation, "useExcitationSaturation", false)
    muscleExcitations = saturateMuscleExcitations(muscleExcitations, ...
        valueOrAlternate(synergyExtrapolation, ...
        "excitationSaturationSharpness", 600));
end
end

function shift = getDelayShift(electromechanicalDelays, muscle)
if numel(electromechanicalDelays) == 1
    shift = electromechanicalDelays / 10;
else
    shift = electromechanicalDelays(muscle) / 10;
end
end
