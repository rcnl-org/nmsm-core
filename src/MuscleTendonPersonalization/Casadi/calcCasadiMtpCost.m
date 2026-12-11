% This function is part of the NMSM Pipeline, see file for full license.
%
% CasADi-safe equivalent of calcMtpCost.m, mirroring its cost-term switch,
% defaults and scaling exactly, on the 2-D layout of
% calcCasadiMtpModeledValues (see there).
%
% Every MTP cost term is a sum of squares, so this returns the stacked
% scaled residual, for which the total cost == residual' * residual;
% prepareMtpCasadiDerivatives uses that to assemble the Hessian from
% first-order derivatives. calcTrackingCostTerm and calcDeviationCostTerm
% set NaN elements to zero; NaN can only come from the experimental data
% here, so prepareMtpCasadiDerivatives drops the residuals that are NaN at
% the initial values instead.
%
% (struct, struct, struct, struct, struct, struct) -> (Array of number)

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

function residual = calcCasadiMtpCost(values, synxModeledValues, ...
    modeledValues, inputs, params, constants)
isSynX = constants.isSynX;
if isSynX
    muscleModeledValues = synxModeledValues;
else
    muscleModeledValues = modeledValues;
end
parts = {};
for i = 1 : length(params.costTerms)
    costTerm = params.costTerms{i};
    if ~costTerm.isEnabled
        continue
    end
    switch costTerm.type
        case "inverse_dynamics_load_tracking_SynX"
            if isSynX
                parts{end + 1} = momentTracking( ...
                    synxModeledValues, constants, costTerm, 2); %#ok<AGROW>
            end
        case "inverse_dynamics_load_tracking"
            parts{end + 1} = momentTracking(modeledValues, constants, ...
                costTerm, 2.5); %#ok<AGROW>
        case "activation_time_constant_deviation"
            target = getErrorCenterOrInitialGuess(costTerm, ...
                inputs.primaryValues{2} / 100);
            parts{end + 1} = deviation( ...
                values.activationTimeConstants / 100 - target, 0, ...
                maxError(costTerm, 0.02)); %#ok<AGROW>
        case "activation_nonlinearity_deviation"
            target = getErrorCenterOrInitialGuess(costTerm, ...
                inputs.primaryValues{3});
            parts{end + 1} = deviation( ...
                values.activationNonlinearityConstants - target, 0, ...
                maxError(costTerm, 0.1)); %#ok<AGROW>
        case "optimal_fiber_length_deviation"
            optimalFiberLength = reshape(inputs.optimalFiberLength, 1, []);
            target = getErrorCenterOrInitialGuess(costTerm, 1) .* ...
                optimalFiberLength;
            parts{end + 1} = deviation(optimalFiberLength .* ...
                values.optimalFiberLengthScaleFactors - target, 0, ...
                maxError(costTerm, 0.1)); %#ok<AGROW>
        case "tendon_slack_length_deviation"
            tendonSlackLength = reshape(inputs.tendonSlackLength, 1, []);
            target = getErrorCenterOrInitialGuess(costTerm, 1) .* ...
                tendonSlackLength;
            parts{end + 1} = deviation(tendonSlackLength .* ...
                values.tendonSlackLengthScaleFactors - target, 0, ...
                maxError(costTerm, 0.1)); %#ok<AGROW>
        case "emg_scale_factor_deviation"
            target = getErrorCenterOrInitialGuess(costTerm, ...
                inputs.primaryValues{4});
            parts{end + 1} = deviation(values.emgScaleFactors - target, ...
                0, maxError(costTerm, 0.2)); %#ok<AGROW>
        case "electromechanical_delay_deviation"
            target = getErrorCenterOrInitialGuess(costTerm, ...
                inputs.electromechanicalDelays);
            parts{end + 1} = deviation( ...
                values.electromechanicalDelays - target, 0, ...
                maxError(costTerm, 0.1)); %#ok<AGROW>
        case "normalized_fiber_length_deviation"
            parts{end + 1} = normalizedFiberLengthDeviation( ...
                muscleModeledValues, constants, costTerm); %#ok<AGROW>
        case "minimum_normalized_fiber_length_deviation"
            parts{end + 1} = normalizedFiberLengthBound( ...
                muscleModeledValues, ...
                params.minNormalizedMuscleFiberLength, false, ...
                costTerm); %#ok<AGROW>
        case "maximum_normalized_fiber_length_deviation"
            parts{end + 1} = normalizedFiberLengthBound( ...
                muscleModeledValues, ...
                params.maxNormalizedMuscleFiberLength, true, ...
                costTerm); %#ok<AGROW>
        case "passive_force_minimization"
            parts{end + 1} = deviation(muscleModeledValues.passiveForce, ...
                errorCenter(costTerm, 0), maxError(costTerm, 50)); %#ok<AGROW>
        case "muscle_excitation_minimization"
            if isSynX
                parts{end + 1} = muscleExcitationMinimization( ...
                    synxModeledValues, inputs, constants, costTerm); %#ok<AGROW>
            end
        case "grouped_normalized_fiber_length_similarity"
            parts{end + 1} = normalizedFiberLengthGroupedSimilarity( ...
                muscleModeledValues, inputs, constants, costTerm); %#ok<AGROW>
        case "grouped_emg_scale_factor_similarity"
            parts{end + 1} = deviation(differencesInGroups( ...
                values.emgScaleFactors, inputs.emgParameterGroups), ...
                errorCenter(costTerm, 0), maxError(costTerm, 0.1)); %#ok<AGROW>
        case "grouped_electromechanical_delay_similarity"
            if numel(values.electromechanicalDelays) > 1
                parts{end + 1} = deviation(differencesInGroups( ...
                    values.electromechanicalDelays, ...
                    inputs.emgParameterGroups), ...
                    errorCenter(costTerm, 0), maxError(costTerm, 0.2)); %#ok<AGROW>
            end
        case "grouped_activation_time_constant_similarity"
            parts{end + 1} = deviation(differencesInGroups( ...
                values.activationTimeConstants / 100, ...
                inputs.activationGroups), errorCenter(costTerm, 0), ...
                maxError(costTerm, 0.02)); %#ok<AGROW>
        case "grouped_activation_nonlinearity_similarity"
            parts{end + 1} = deviation(differencesInGroups( ...
                values.activationNonlinearityConstants, ...
                inputs.activationGroups), errorCenter(costTerm, 0), ...
                maxError(costTerm, 0.1)); %#ok<AGROW>
        case "grouped_activation_similarity"
            parts{end + 1} = activationSimilarity(muscleModeledValues, ...
                inputs, constants, costTerm); %#ok<AGROW>
        case "extrapolated_muscle_activation_minimization"
            if isSynX
                lowestIndex = min(cell2mat( ...
                    inputs.normalizedFiberLengthGroups)) - 1;
                missing = reshape(cell2mat(inputs.synergyExtrapolation ...
                    .missingEmgChannelGroups), 1, []) - lowestIndex;
                parts{end + 1} = deviation(selectMuscles( ...
                    synxModeledValues.muscleActivations, missing, ...
                    constants), errorCenter(costTerm, 0), ...
                    maxError(costTerm, 0.3)); %#ok<AGROW>
            end
        case "residual_muscle_activation_minimization"
            if isSynX
                measured = getMeasuredMuscles(inputs, constants);
                parts{end + 1} = deviation(selectMuscles( ...
                    synxModeledValues.muscleActivations, measured, ...
                    constants) - selectMuscles( ...
                    modeledValues.muscleActivations, measured, ...
                    constants), errorCenter(costTerm, 0), ...
                    maxError(costTerm, 0.3)); %#ok<AGROW>
            end
        otherwise
            throw(MException('', 'Cost term %s is not valid for MTP', ...
                costTerm.type))
    end
end
residual = vertcat(parts{:});
if isempty(residual)
    residual = zeros(0, 1);
end
end

function value = errorCenter(costTerm, default)
value = valueOrAlternate(costTerm, "errorCenter", default);
end

function value = maxError(costTerm, default)
value = valueOrAlternate(costTerm, "maxAllowableError", default);
end

% calcDeviationCostTerm as a residual: its cost is residual' * residual
function residual = deviation(value, errorCenter, maxAllowableError)
residual = toColumn((value - errorCenter) ./ maxAllowableError) / ...
    sqrt(numel(value));
end

% calcMomentTrackingCost and calcSynergyExtrapolationMomentTrackingCost
% (calcTrackingCostTerm)
function residual = momentTracking(modeledValues, constants, costTerm, ...
    defaultMaxError)
residual = deviation(modeledValues.muscleJointMoments - ...
    constants.inverseDynamicsMoments, errorCenter(costTerm, 0), ...
    maxError(costTerm, defaultMaxError));
end

% calcNormalizedFiberLengthDeviationCost: magnitude (calcMagnitudeDeviations)
% and shape (calcShapeDeviations) deviations from the initial fiber lengths
function residual = normalizedFiberLengthDeviation(modeledValues, ...
    constants, costTerm)
center = errorCenter(costTerm, 0);
maximumAllowableError = maxError(costTerm, 0.1);
numMuscles = constants.numMuscles;
optimized = modeledValues.normalizedFiberLength;
original = constants.experimentalNormalizedFiberLength;
magnitudeDeviation = meanOverTrials(optimized, numMuscles) - ...
    meanOverTrials(original, numMuscles);
shapeDeviation = (optimized - expandMuscleRow(muscleMeans(optimized, ...
    numMuscles), constants.numTrials, size(optimized, 1))) - ...
    (original - expandMuscleRow(muscleMeans(original, numMuscles), ...
    constants.numTrials, size(original, 1)));
residual = [deviation(magnitudeDeviation, center, maximumAllowableError); ...
    deviation(shapeDeviation, center, maximumAllowableError)];
end

% calcMinimumNormalizedFiberLengthMtpDeviationCost and
% calcMaximumNormalizedFiberLengthMtpDeviationCost: the extreme fiber
% length of each trial and muscle, zero when it is within the limit
function residual = normalizedFiberLengthBound(modeledValues, limit, ...
    isMaximum, costTerm)
lengths = modeledValues.normalizedFiberLength;
numColumns = size(lengths, 2);
if isa(lengths, 'casadi.SX')
    extremes = cell(numColumns, 1);
    for column = 1 : numColumns
        if isMaximum
            extreme = mmax(lengths(:, column));
            extremes{column} = if_else(extreme < limit, 0, extreme);
        else
            extreme = mmin(lengths(:, column));
            extremes{column} = if_else(extreme > limit, 0, extreme);
        end
    end
    extremes = vertcat(extremes{:});
else
    if isMaximum
        extremes = max(lengths, [], 1)';
        extremes(extremes < limit) = 0;
    else
        extremes = min(lengths, [], 1)';
        extremes(extremes > limit) = 0;
    end
end
residual = deviation(extremes, errorCenter(costTerm, 0), ...
    maxError(costTerm, 0.05));
end

% calcMuscleExcitationMinimizationCost: sum((sqrt(0.1) * 30 / maxError *
% (e - errorCenter) ^ 8) ^ 2) over the measured muscles' unpadded
% excitations before the time delay, not divided by the number of elements
function residual = muscleExcitationMinimization(synxModeledValues, ...
    inputs, constants, costTerm)
center = errorCenter(costTerm, 0.5);
maximumAllowableError = maxError(costTerm, 0.25);
measured = getMeasuredMuscles(inputs, constants);
excitations = selectMuscles(synxModeledValues.muscleExcitationsNoTDelay, ...
    measured, constants);
excitations = excitations(constants.numPaddingFrames + 1 : ...
    constants.numEmgFrames - constants.numPaddingFrames, :);
residual = sqrt(0.1) .* toColumn(30 / maximumAllowableError * ...
    (excitations - center) .^ 8);
end

% CasADi's reshape needs both sizes
function column = toColumn(matrix)
column = reshape(matrix, numel(matrix), 1);
end

% calcNormalizedFiberLengthGroupedSimilarityCost
function residual = normalizedFiberLengthGroupedSimilarity( ...
    modeledValues, inputs, constants, costTerm)
center = errorCenter(costTerm, 0);
maximumAllowableError = maxError(costTerm, 0.05);
groups = inputs.normalizedFiberLengthGroups;
lowestIndex = min(cell2mat(groups)) - 1;
magnitudeParts = cell(1, numel(groups));
shapeParts = cell(1, numel(groups));
for i = 1 : numel(groups)
    muscles = groups{i} - lowestIndex;
    optimized = selectMuscles(modeledValues.normalizedFiberLength, ...
        muscles, constants);
    original = selectMuscles( ...
        constants.experimentalNormalizedFiberLength, muscles, constants);
    % calcMeanDeviations
    originalMean = mean(original, "all");
    meanOptimized = muscleMeans(optimized, numel(muscles)) - originalMean;
    meanOriginal = muscleMeans(original, numel(muscles)) - originalMean;
    difference = meanOptimized - meanOriginal;
    magnitudeParts{i} = difference - sum(difference, 2) / numel(muscles);
    shapeParts{i} = meanShapeDeviations(optimized, numel(muscles), ...
        constants.numTrials);
end
residual = [deviation(horzcat(magnitudeParts{:}), center, ...
    maximumAllowableError); deviation(horzcat(shapeParts{:}), center, ...
    maximumAllowableError)];
end

% calcActivationSimilarityCost
function residual = activationSimilarity(modeledValues, inputs, ...
    constants, costTerm)
center = errorCenter(costTerm, 0);
maximumAllowableError = maxError(costTerm, 0.1);
groups = inputs.activationGroups;
lowestIndex = min(cell2mat(groups)) - 1;
magnitudeParts = cell(1, numel(groups));
shapeParts = cell(1, numel(groups));
for i = 1 : numel(groups)
    muscles = groups{i} - lowestIndex;
    activations = selectMuscles(modeledValues.muscleActivations, ...
        muscles, constants);
    means = muscleMeans(activations, numel(muscles));
    magnitudeParts{i} = means - sum(means, 2) / numel(muscles);
    shapeParts{i} = meanShapeDeviations(activations, numel(muscles), ...
        constants.numTrials);
end
residual = [deviation(horzcat(magnitudeParts{:}), center, ...
    maximumAllowableError); deviation(horzcat(shapeParts{:}), center, ...
    maximumAllowableError)];
end

% calcDifferencesInEmgGroups
function deviations = differencesInGroups(parameters, groups)
deviations = [];
if isempty(groups)
    return
end
lowestIndex = min(cell2mat(groups)) - 1;
parts = cell(1, numel(groups));
for i = 1 : numel(groups)
    groupParameters = parameters(groups{i} - lowestIndex);
    parts{i} = groupParameters - sum(groupParameters, 2) / ...
        numel(groups{i});
end
deviations = horzcat(parts{:});
end

% calcMeanShapeDeviations: each muscle's curves less their overall mean,
% then less the mean over the group's muscles at each trial and frame
function shapeDeviations = meanShapeDeviations(curves, numMuscles, ...
    numTrials)
shapes = curves - expandMuscleRow(muscleMeans(curves, numMuscles), ...
    numTrials, size(curves, 1));
blocks = cell(1, numTrials);
for trial = 1 : numTrials
    block = shapes(:, (trial - 1) * numMuscles + (1 : numMuscles));
    blocks{trial} = block - repmat(sum(block, 2) / numMuscles, 1, ...
        numMuscles);
end
shapeDeviations = horzcat(blocks{:});
end

% mean(curves, 1) of the 3-D original: [numFrames x numMuscles]
function means = meanOverTrials(curves, numMuscles)
numTrials = size(curves, 2) / numMuscles;
total = curves(:, 1 : numMuscles);
for trial = 2 : numTrials
    total = total + curves(:, (trial - 1) * numMuscles + (1 : numMuscles));
end
means = total / numTrials;
end

% mean(mean(curves, 1), 3) of the 3-D original: [1 x numMuscles]
function means = muscleMeans(curves, numMuscles)
trialMeans = meanOverTrials(curves, numMuscles);
means = sum(trialMeans, 1) / size(trialMeans, 1);
end

% A [1 x numMuscles] row repeated for every trial column and frame row
function expanded = expandMuscleRow(row, numTrials, numFrames)
expanded = repmat(row, numFrames, numTrials);
end

% curves(:, muscles, :) of the 3-D original, columns ordered by trial,
% then by the given muscles
function selected = selectMuscles(curves, muscles, constants)
muscles = reshape(muscles, 1, []);
columns = reshape(((0 : constants.numTrials - 1)' * ...
    constants.numMuscles + muscles)', 1, []);
selected = curves(:, columns);
end

function measured = getMeasuredMuscles(inputs, constants)
measured = setdiff(1 : constants.numMuscles, ...
    [inputs.synergyExtrapolation.missingEmgChannelGroups{:}]);
end
