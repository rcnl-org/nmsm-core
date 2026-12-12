% This function is part of the NMSM Pipeline, see file for full license.
%
% Builds the per-column stage of the CasADi MTP graph as small SX
% Functions mapped over columns. For each (trial, muscle) column of each
% path (EMG, then synergy extrapolation) it computes the excitation (the
% time-delayed EMG, or the time-delayed synergy extrapolation excitation
% with its optional saturation), the muscle activation dynamics, the fiber
% length and velocity and the muscle's force multiplier
% a * fl * fv + fp, the factor of its moment about every joint. This
% stage holds the electromechanical delay candidates, the frame-by-frame
% activation recursion and the force curves, most of the flat graph;
% differentiating one column once instead of every column inside one
% large graph is what keeps the CasADi setup short (see
% prepareMtpCasadiMappedDerivatives).
%
% Each column takes a short vector of inputs, the column inputs, that
% depend on the design variables:
%   EMG                     [shift; emgScaleFactor; activationTimeConstant;
%                           activationNonlinearity; optimalFiberLength
%                           scale factor; tendonSlackLength scale factor]
%   synergy extrapolation   [shift; activationTimeConstant;
%                           activationNonlinearity; emgScaleFactor;
%                           optimalFiberLength scale factor;
%                           tendonSlackLength scale factor; base weights
%                           and offset; residual weights and offset]
% where shift is the electromechanical delay / 10 and the synergy weights
% are the ones the column's excitation uses (makeCasadiSynXColumnRecipes),
% and returns [activations; forceMultipliers], [2 * numFrames x 1].
% Numeric per-column data (the EMG spline coefficients, the processed EMG
% of measured muscles, the muscle-tendon lengths and velocities and the
% muscle properties) is a parameter input. The spline breaks, delay
% candidate tables, evaluation times, time step and synergy commands are
% constants of the Function, so columns that share them (in practice
% every muscle of a trial with the same kind of synergy excitation) form
% one group with one Function mapped over its columns.
%
% columns.q        SX vector of every column input, a function of the
%                  design variables (path, then column, then input)
% columns.numQ     numel(columns.q)
% columns.numZ     number of column outputs, every column of every path
%                  stacked
% columns.groups   cell of structs, one per group:
%   qIndices       [numInputs x numGroupColumns] indices into columns.q
%   zIndices       [2 * numFrames x numGroupColumns] indices of the outputs
%   parameters     {numeric [numParameters x numGroupColumns]}
%   valueFcn       (inputs, parameters) -> outputs
%   vjpFcn         (inputs, parameters, weights) -> (d outputs /
%                  d inputs)' * weights
%   jacobianFcn    (inputs, parameters) -> (outputs, dense Jacobian
%                  [2 * numFrames x numInputs * numGroupColumns])
%   hessianFcn     (inputs, parameters, weights) -> dense Hessian of
%                  weights' * outputs, [numInputs x numInputs *
%                  numGroupColumns]
% jacobianFcn and hessianFcn are only built when includeHessian is true.
%
% (struct, struct, struct, logical) -> (struct)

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

function columns = makeCasadiMtpColumnFunctions(values, inputs, ...
    constants, includeHessian)
paths = "emg";
recipes = [];
if constants.isSynX
    paths(end + 1) = "synx";
    recipes = makeCasadiSynXColumnRecipes(inputs, constants);
end
numColumns = constants.numTrials * constants.numMuscles;
numOutputs = 2 * constants.numFrames;
qParts = {};
groups = {};
qOffset = 0;
zOffset = 0;
for path = paths
    columnInputs = cell(numColumns, 1);
    keys = {};
    members = {};
    for column = 1 : numColumns
        [columnInputs{column}, key] = makeColumnInputs(path, values, ...
            constants, recipes, column);
        match = find(cellfun(@(k) isequal(k, key), keys), 1);
        if isempty(match)
            keys{end + 1} = key; %#ok<AGROW>
            members{end + 1} = column; %#ok<AGROW>
        else
            members{match}(end + 1) = column;
        end
    end
    inputOffsets = cumsum([0; cellfun(@(q) q.size1(), columnInputs)]);
    qParts{end + 1} = vertcat(columnInputs{:}); %#ok<AGROW>
    for i = 1 : numel(members)
        groupColumns = members{i};
        numInputs = columnInputs{groupColumns(1)}.size1();
        group = makeGroup(path, groupColumns, inputs, constants, ...
            recipes, numInputs, includeHessian);
        group.qIndices = qOffset + inputOffsets(groupColumns)' + ...
            (1 : numInputs)';
        group.zIndices = zOffset + (groupColumns - 1) * numOutputs + ...
            (1 : numOutputs)';
        groups{end + 1} = group; %#ok<AGROW>
    end
    qOffset = qOffset + inputOffsets(end);
    zOffset = zOffset + numOutputs * numColumns;
end
columns.q = vertcat(qParts{:});
columns.numQ = qOffset;
columns.numZ = zOffset;
columns.groups = groups;
end

% The column's inputs (SX) and the data that decides which Function it
% can share: columns with equal keys have equal Function constants and
% input sizes
function [columnInputs, key] = makeColumnInputs(path, values, ...
    constants, recipes, column)
import casadi.*
trial = constants.trialOfColumn(column);
muscle = constants.muscleOfColumn(column);
shift = getDelayShift(values.electromechanicalDelays, muscle);
fiberInputs = {SX(values.optimalFiberLengthScaleFactors(muscle)), ...
    SX(values.tendonSlackLengthScaleFactors(muscle))};
if path == "emg"
    columnInputs = vertcat(SX(shift), ...
        SX(values.emgScaleFactors(muscle)), ...
        SX(values.activationTimeConstants(muscle)), ...
        SX(values.activationNonlinearityConstants(muscle)), ...
        fiberInputs{:});
    table = constants.emgTables{trial, muscle};
    key = {trial, constants.emgBreaks{trial, muscle}, table.pieces, ...
        table.thresholds, size(constants.emgCoefficients{trial, muscle})};
else
    recipe = recipes(column);
    weights = values.synergyWeights;
    columnInputs = vertcat(SX(shift), ...
        SX(values.activationTimeConstants(muscle)), ...
        SX(values.activationNonlinearityConstants(muscle)), ...
        SX(values.emgScaleFactors(muscle)), fiberInputs{:}, ...
        SX(toColumn(weights(recipe.baseWeightIndices))), ...
        SX(toColumn(weights(recipe.residualWeightIndices))));
    table = constants.synxTables{trial, muscle};
    key = {trial, table.pieces, table.thresholds, ...
        recipe.baseCommands, recipe.residualCommands};
end
end

% One Function for the group's first column, with its constants, mapped
% over all the group's columns
function group = makeGroup(path, groupColumns, inputs, constants, ...
    recipes, numInputs, includeHessian)
import casadi.*
numFrames = constants.numFrames;
column = groupColumns(1);
trial = constants.trialOfColumn(column);
muscle = constants.muscleOfColumn(column);
activationConstants.muscleOfColumn = 1;
activationConstants.timeIntervalOfColumn = ...
    constants.timeIntervalOfColumn(column);
activationConstants.numEmgFrames = constants.numEmgFrames;
activationConstants.numPaddingFrames = constants.numPaddingFrames;
q = SX.sym('q', numInputs);
if path == "emg"
    % [shift; scale; activation time constant; nonlinearity; fiber]
    coefficientSize = size(constants.emgCoefficients{trial, muscle});
    excitationParameters = SX.sym('emgCoefficients', ...
        prod(coefficientSize));
    delayed = calcCasadiDelayedSpline(reshape(excitationParameters, ...
        coefficientSize), constants.emgBreaks{trial, muscle}, ...
        constants.emgTables{trial, muscle}, ...
        constants.interpolationTimes{trial}, q(1));
    excitations = delayed .* q(2);
    activationInputs = q(3 : 4);
    fiberInputs = q(5 : 6);
    excitationData = @(trial, muscle) reshape( ...
        constants.emgCoefficients{trial, muscle}, [], 1);
else
    % [shift; activation time constant; nonlinearity; scale; fiber;
    % synergy weights]
    recipe = recipes(column);
    sampleFrames = constants.synxSampleFrames;
    numBaseWeights = numel(recipe.baseWeightIndices);
    baseWeights = q(6 + (1 : numBaseWeights));
    residualWeights = q(6 + numBaseWeights + 1 : end);
    if isempty(recipe.baseCommands)
        excitationParameters = SX.sym('emg', numel(sampleFrames));
        baseCommands = [];
    else
        excitationParameters = SX.sym('emg', 0, 1);
        baseCommands = recipe.baseCommands(sampleFrames, :);
    end
    residualCommands = [];
    if ~isempty(recipe.residualCommands)
        residualCommands = recipe.residualCommands(sampleFrames, :);
    end
    samples = calcCasadiSynXUndelayedExcitation(baseCommands, ...
        baseWeights, excitationParameters, q(4), residualCommands, ...
        residualWeights);
    excitations = calcCasadiDelayedSynXSamples(samples, ...
        constants.synxSplineMatrices{trial}, constants.synxBreaks{trial}, ...
        constants.synxTables{trial, muscle}, ...
        constants.interpolationTimes{trial}, q(1));
    synergyExtrapolation = inputs.synergyExtrapolation;
    if valueOrAlternate(synergyExtrapolation, ...
            "useExcitationSaturation", false)
        excitations = saturateMuscleExcitations(excitations, ...
            valueOrAlternate(synergyExtrapolation, ...
            "excitationSaturationSharpness", 600));
    end
    activationInputs = q(2 : 3);
    fiberInputs = q(5 : 6);
    if isempty(recipe.baseCommands)
        excitationData = @(trial, muscle) recipes((trial - 1) * ...
            constants.numMuscles + muscle).emg(sampleFrames);
    else
        excitationData = @(trial, muscle) zeros(0, 1);
    end
end
activations = calcCasadiMtpActivations(excitations, ...
    activationInputs(1), activationInputs(2), activationConstants);

% Fiber values and the force multiplier, as calcCasadiMtpModeledValues
% and its calcMuscleJointMoments2d compute them
muscleParameters = SX.sym('muscle', 2 * numFrames + 3);
fiberConstants.muscleOfColumn = 1;
fiberConstants.numFrames = numFrames;
fiberConstants.muscleTendonLength = muscleParameters(1 : numFrames);
fiberConstants.muscleTendonVelocity = muscleParameters(numFrames + ...
    (1 : numFrames));
muscleProperties.optimalFiberLength = muscleParameters(2 * numFrames + 1);
muscleProperties.tendonSlackLength = muscleParameters(2 * numFrames + 2);
muscleProperties.pennationAngle = muscleParameters(2 * numFrames + 3);
muscleProperties.vMaxFactor = inputs.vMaxFactor;
scaleFactors.optimalFiberLengthScaleFactors = fiberInputs(1);
scaleFactors.tendonSlackLengthScaleFactors = fiberInputs(2);
fiberValues = calcCasadiMtpFiberValues(scaleFactors, muscleProperties, ...
    fiberConstants);
forceMultipliers = activations .* fiberValues.activeForceMultiplier .* ...
    fiberValues.velocityForceMultiplier + ...
    fiberValues.passiveForceMultiplier;
outputs = [activations; forceMultipliers];

parameterSymbols = [excitationParameters; muscleParameters];
numGroupColumns = numel(groupColumns);
parameters = zeros(parameterSymbols.size1(), numGroupColumns);
for k = 1 : numGroupColumns
    groupColumn = groupColumns(k);
    groupTrial = constants.trialOfColumn(groupColumn);
    groupMuscle = constants.muscleOfColumn(groupColumn);
    parameters(:, k) = [excitationData(groupTrial, groupMuscle); ...
        constants.muscleTendonLength(:, groupColumn); ...
        constants.muscleTendonVelocity(:, groupColumn); ...
        inputs.optimalFiberLength(groupMuscle); ...
        inputs.tendonSlackLength(groupMuscle); ...
        inputs.pennationAngle(groupMuscle)];
end
group.parameters = {parameters};

symbolicInputs = {q, parameterSymbols};
weights = SX.sym('w', numel(outputs));
name = sprintf('mtpColumn_%s_%d', path, column);
group.valueFcn = mapFunction(Function(name, symbolicInputs, ...
    {outputs}), numGroupColumns);
group.vjpFcn = mapFunction(Function([name '_vjp'], ...
    [symbolicInputs, {weights}], {jtimes(outputs, q, weights, true)}), ...
    numGroupColumns);
if includeHessian
    group.jacobianFcn = mapFunction(Function([name '_jacobian'], ...
        symbolicInputs, {outputs, densify(jacobian(outputs, q))}), ...
        numGroupColumns);
    group.hessianFcn = mapFunction(Function([name '_hessian'], ...
        [symbolicInputs, {weights}], {densify(hessian(weights.' * ...
        outputs, q))}), numGroupColumns);
end
end

function mapped = mapFunction(columnFunction, numColumns)
mapped = columnFunction.map(numColumns, 'serial');
end

function shift = getDelayShift(electromechanicalDelays, muscle)
if numel(electromechanicalDelays) == 1
    shift = electromechanicalDelays / 10;
else
    shift = electromechanicalDelays(muscle) / 10;
end
end

function column = toColumn(x)
column = reshape(x, numel(x), 1);
end
