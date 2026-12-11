% This function is part of the NMSM Pipeline, see file for full license.
%
% Precomputes the numeric data the CasADi MTP graph uses, once per
% optimization round: experimental data flattened to the 2-D layout of
% calcCasadiMtpModeledValues, the spline pieces the electromechanical
% delay can reach within its bounds (makeCasadiDelayedSplineTable), and,
% with synergy extrapolation, the linear map from excitation samples to
% spline coefficients.
%
% lowerBounds and upperBounds are the round's design variable bounds
% (as passed to fmincon), used for the electromechanical delay range.
%
% (struct, Cell, Array of boolean, Array of number, Array of number) ->
% (struct)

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

function constants = prepareCasadiMtpConstants(inputs, primaryValues, ...
    isIncluded, lowerBounds, upperBounds)
numTrials = size(inputs.emgTime, 1);
numMuscles = numel(inputs.muscleNames);
constants.numTrials = numTrials;
constants.numMuscles = numMuscles;
constants.numEmgFrames = size(inputs.emgTime, 2);
constants.numFrames = size(inputs.muscleTendonLength, 3);
constants.numJoints = size(inputs.momentArms, 2);
constants.numPaddingFrames = inputs.numPaddingFrames;
constants.isSynX = isfield(inputs, "synergyExtrapolation");
constants.muscleOfColumn = repmat(1 : numMuscles, 1, numTrials);
constants.trialOfColumn = repelem(1 : numTrials, numMuscles);
timeInterval = mean(diff(inputs.emgTime, 1, 2), 2);
constants.timeIntervalOfColumn = reshape( ...
    timeInterval(constants.trialOfColumn), 1, []);

constants.muscleTendonLength = flattenMuscleData(inputs.muscleTendonLength);
constants.muscleTendonVelocity = flattenMuscleData( ...
    inputs.muscleTendonVelocity);
constants.experimentalNormalizedFiberLength = flattenMuscleData( ...
    inputs.normalizedFiberLength);
constants.inverseDynamicsMoments = flattenMuscleData( ...
    inputs.inverseDynamicsMoments);
constants.momentArms = cell(numTrials, constants.numJoints);
for trial = 1 : numTrials
    for joint = 1 : constants.numJoints
        constants.momentArms{trial, joint} = reshape(permute( ...
            inputs.momentArms(trial, joint, :, :), [4 3 1 2]), ...
            constants.numFrames, numMuscles);
    end
end

% Evaluation times of calcEmgDataWithCommonTimeDelay and
% calcEmgDataWithMuscleSpecificTimeDelay
timeIntervalInterp = linspace(0, 1, constants.numEmgFrames)';
constants.interpolationTimes = cell(1, numTrials);
for trial = 1 : numTrials
    constants.interpolationTimes{trial} = (inputs.emgTime(trial, end) - ...
        inputs.emgTime(trial, 1)) * timeIntervalInterp + ...
        inputs.emgTime(trial, 1);
end

[minimumShift, maximumShift] = getDelayShiftRange(primaryValues, ...
    isIncluded, lowerBounds, upperBounds, numMuscles);
constants.emgCoefficients = cell(numTrials, numMuscles);
constants.emgBreaks = cell(numTrials, numMuscles);
constants.emgTables = cell(numTrials, numMuscles);
for trial = 1 : numTrials
    for muscle = 1 : numMuscles
        pp = inputs.emgSplines{trial, muscle};
        constants.emgCoefficients{trial, muscle} = pp.coefs;
        constants.emgBreaks{trial, muscle} = pp.breaks;
        constants.emgTables{trial, muscle} = makeCasadiDelayedSplineTable( ...
            pp.breaks, constants.interpolationTimes{trial}, ...
            minimumShift(muscle), maximumShift(muscle));
    end
end

if constants.isSynX
    % createEmgSignals splines every fourth sample
    constants.synxSampleFrames = 1 : 4 : constants.numEmgFrames;
    constants.synxBreaks = cell(1, numTrials);
    constants.synxSplineMatrices = cell(1, numTrials);
    constants.synxTables = cell(numTrials, numMuscles);
    for trial = 1 : numTrials
        breaks = inputs.emgTime(trial, constants.synxSampleFrames);
        constants.synxBreaks{trial} = breaks;
        constants.synxSplineMatrices{trial} = makeSplineMatrices(breaks);
        for muscle = 1 : numMuscles
            constants.synxTables{trial, muscle} = ...
                makeCasadiDelayedSplineTable(breaks, ...
                constants.interpolationTimes{trial}, ...
                minimumShift(muscle), maximumShift(muscle));
        end
    end
end
end

% [numTrials x numColumns x numFrames] -> [numFrames x numTrials*numColumns]
% with column (trial - 1) * numColumns + column
function flat = flattenMuscleData(data)
flat = reshape(permute(data, [3 2 1]), size(data, 3), ...
    size(data, 1) * size(data, 2));
end

% The range of the delay shift (electromechanical delay / 10) for each
% muscle: the round's bounds when the delays are design variables, the
% fixed value otherwise
function [minimumShift, maximumShift] = getDelayShiftRange( ...
    primaryValues, isIncluded, lowerBounds, upperBounds, numMuscles)
if isIncluded(1)
    [startIndex, endIndex] = findIsIncludedStartAndEndIndex( ...
        primaryValues, isIncluded, 1);
    minimumShift = lowerBounds(startIndex : endIndex) / 10;
    maximumShift = upperBounds(startIndex : endIndex) / 10;
else
    minimumShift = primaryValues{1} / 10;
    maximumShift = primaryValues{1} / 10;
end
if numel(minimumShift) == 1
    minimumShift = repmat(minimumShift, 1, numMuscles);
    maximumShift = repmat(maximumShift, 1, numMuscles);
end
end

% matrices{order} maps the data at the breaks to column order of the
% coefficients of spline(breaks, data): a not-a-knot spline is linear in
% its data, so each column of the map is the spline of a unit vector
function matrices = makeSplineMatrices(breaks)
numBreaks = numel(breaks);
basis = spline(breaks, [1, zeros(1, numBreaks - 1)]);
numPieces = basis.pieces;
order = basis.order;
matrices = repmat({zeros(numPieces, numBreaks)}, 1, order);
for i = 1 : numBreaks
    unitVector = zeros(1, numBreaks);
    unitVector(i) = 1;
    pp = spline(breaks, unitVector);
    for j = 1 : order
        matrices{j}(:, i) = pp.coefs(:, j);
    end
end
end
