% This function is part of the NMSM Pipeline, see file for full license.
%
% Same result as the flat graph of prepareMtpCasadiDerivatives, built in
% stages so that CasADi only differentiates small expressions:
%
%   q = Q(x)      the column inputs (makeCasadiMtpColumnFunctions), a
%                 short SX expression of the design variables x
%   z = G(q)      every column's muscle activations and force multipliers,
%                 from one small SX Function per group of columns mapped
%                 over the columns
%   u = P * z     the activations and the joint moments; the moments are
%                 linear in the force multipliers (moment arm * maximum
%                 isometric force * cos(pennation)), so P is a constant
%                 sparse matrix
%   r = R(x, u)   the residual, an SX expression of x and of u as
%                 independent symbols (fiber lengths and the cost terms)
%
% The flat graph spends its setup differentiating the activation
% recursion and delay candidates of every column, and the joint moments,
% whose rows each depend on every muscle. Here each column Function is
% differentiated once, the moments are a matrix, and R is cheap.
%
% The derivatives are combined by the chain rule. With Gq the
% block-diagonal Jacobian of G, Qx and Rx, Ru the Jacobians of Q and R,
% and Ux = P * Gq * Qx:
%   gradient of r'r   2 * (Rx' * r + Qx' * Gq' * P' * Ru' * r)
%   Jacobian of r     J = Rx + Ru * Ux
%   sum_k w_k * Hessian(r_k) = Lxx + Lxu * Ux + Ux' * Lux + Ux' * Luu * Ux
%                     + Qx' * blkdiag(Hessian(mu_c' * G_c)) * Qx
% where L is the Hessian of w' * R + nu' * Q with respect to (x, u),
% mu = P' * Ru' * w and nu = Gq' * mu. The cost and the cost and
% gradient are MX Functions that chain the stage Functions (no MX
% differentiation); the Hessian is assembled in MATLAB from the stage
% Jacobians and Hessians. Everything is exact, as in
% prepareMtpCasadiDerivatives.
%
% (Array of number, Cell, Array of boolean, Array of number,
% Array of number, struct, struct, logical) -> (struct)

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

function derivatives = prepareMtpCasadiMappedDerivatives(initialValues, ...
    primaryValues, isIncluded, lowerBounds, upperBounds, inputs, params, ...
    includeHessian)
if nargin < 8
    includeHessian = true;
end
if isempty(which('casadi.SX'))
    error(['MTP: use_casadi is true but CasADi is not on the MATLAB ' ...
        'path. Add the CasADi folder with addpath.'])
end
fprintf('Setting up CasADi ...\n');
setupTic = tic;
import casadi.*
numDesignVariables = numel(initialValues);
x = SX.sym('x', numDesignVariables);
values = makeMtpValuesAsStruct(x.', primaryValues, isIncluded, inputs);
constants = prepareCasadiMtpConstants(inputs, primaryValues, ...
    isIncluded, lowerBounds, upperBounds);
columns = makeCasadiMtpColumnFunctions(values, inputs, constants, ...
    includeHessian);
[outputMap, layout] = makeOutputMap(inputs, constants, columns.numZ);

% The residual with the activations and moments as independent symbols
u = SX.sym('u', size(outputMap, 1));
stageValues.muscleActivations = reshape(u(layout.emg.activations), ...
    constants.numFrames, layout.numColumns);
stageValues.muscleJointMoments = reshape(u(layout.emg.moments), ...
    constants.numFrames, layout.numMomentColumns);
if constants.isSynX
    stageValues.synxMuscleActivations = reshape( ...
        u(layout.synx.activations), constants.numFrames, ...
        layout.numColumns);
    stageValues.synxMuscleJointMoments = reshape( ...
        u(layout.synx.moments), constants.numFrames, ...
        layout.numMomentColumns);
    [~, stageValues.synxMuscleExcitationsNoTDelay] = ...
        calcCasadiMuscleExcitationsSynX(values, inputs, constants, false);
end
[modeledValues, synxModeledValues] = calcCasadiMtpModeledValues( ...
    values, inputs, constants, stageValues);
residual = SX(calcCasadiMtpCost(values, synxModeledValues, ...
    modeledValues, inputs, params, constants));
constraints = SX(calcCasadiMtpConstraints( ...
    modeledValues.normalizedFiberLength, constants));

% MX chain x -> q -> z -> u
columnInputsFn = Function('mtpColumnInputs', {x}, {columns.q});
outputMapDm = DM(outputMap);
xMx = MX.sym('x', numDesignVariables);
qMx = columnInputsFn(xMx);
uMx = mtimes(outputMapDm, evaluateColumns(columns, qMx));
residual = removeNanResiduals(residual, x, u, ...
    Function('mtpStageValues', {xMx}, {uMx}), initialValues);
objective = residual.' * residual;

objectiveFn = Function('mtpObjective', {x, u}, {objective});
objectiveGradientFn = Function('mtpObjectiveGradient', {x, u}, ...
    {objective, gradient(objective, x), gradient(objective, u)});
columnWeights = SX.sym('columnWeights', columns.numQ);
columnInputsVjpFn = Function('mtpColumnInputsVjp', {x, columnWeights}, ...
    {jtimes(columns.q, x, columnWeights, true)});
[objectiveMx, gradientXMx, gradientUMx] = objectiveGradientFn(xMx, uMx);
gradientMx = gradientXMx + columnInputsVjpFn(xMx, ...
    evaluateColumnsVjp(columns, qMx, mtimes(outputMapDm.', gradientUMx)));
costFn = Function('mtpCost', {xMx}, {objectiveFn(xMx, uMx)});
costAndGradientFn = Function('mtpCostAndGradient', {xMx}, ...
    {objectiveMx, gradientMx});
constraintFn = Function('mtpConstraints', {x}, ...
    {constraints, jacobian(constraints, x)});
derivatives.costFcn = @(values) evalCostAndGradient(costFn, ...
    costAndGradientFn, values);
derivatives.constraintFcn = @(values) evalConstraints(constraintFn, ...
    values);
derivatives.hessianFcn = [];

if includeHessian
    stages.columns = addSparseIndices(columns);
    stages.outputMap = outputMap;
    stages.columnInputsJacobianFn = Function('mtpColumnInputsJacobian', ...
        {x}, {columns.q, jacobian(columns.q, x)});
    stages.residualJacobianFn = Function('mtpResidualJacobian', {x, u}, ...
        {residual, jacobian(residual, x), jacobian(residual, u)});
    residualWeights = SX.sym('residualWeights', residual.size1());
    curvature = hessian(residualWeights.' * residual + ...
        columnWeights.' * columns.q, [x; u]);
    xRange = 1 : numDesignVariables;
    uRange = numDesignVariables + (1 : u.size1());
    stages.residualCurvatureFn = Function('mtpResidualCurvature', ...
        {x, u, residualWeights, columnWeights}, ...
        {curvature(xRange, xRange), curvature(xRange, uRange), ...
        curvature(uRange, uRange)});
    constraintMultipliers = SX.sym('constraintMultipliers', ...
        constraints.size1());
    stages.constraintCurvatureFn = Function('mtpConstraintCurvature', ...
        {x, constraintMultipliers}, ...
        {hessian(constraintMultipliers.' * constraints, x)});
    derivatives.hessianFcn = @(values, lambdaStruct) ...
        evalLagrangianHessian(stages, values, lambdaStruct);
end
fprintf('CasADi setup done! Time=%.2fs\n', toc(setupTic));
end

% The sparse map from the column outputs z (activations and force
% multipliers of each column, see makeCasadiMtpColumnFunctions) to the
% stage values u the residual uses: for each path the activations
% [numFrames x numColumns] and the joint moments
% [numFrames x numTrials*numJoints], as calcMuscleJointMoments2d in
% calcCasadiMtpModeledValues computes them
function [outputMap, layout] = makeOutputMap(inputs, constants, numZ)
numFrames = constants.numFrames;
numMuscles = constants.numMuscles;
numJoints = constants.numJoints;
paths = "emg";
if constants.isSynX
    paths(end + 1) = "synx";
end
layout.numColumns = constants.numTrials * numMuscles;
layout.numMomentColumns = constants.numTrials * numJoints;
maxForceCosPennation = reshape(inputs.maxIsometricForce, 1, []) .* ...
    cos(reshape(inputs.pennationAngle, 1, []));
numActivations = numFrames * layout.numColumns;
numMoments = numFrames * layout.numMomentColumns;
[rows, cols, entries] = deal({});
uOffset = 0;
zOffset = 0;
frames = (1 : numFrames)';
for path = paths
    layout.(path).activations = uOffset + (1 : numActivations);
    layout.(path).moments = uOffset + numActivations + (1 : numMoments);
    for column = 1 : layout.numColumns
        rows{end + 1} = uOffset + (column - 1) * numFrames + frames; %#ok<AGROW>
        cols{end + 1} = zOffset + (column - 1) * 2 * numFrames + frames; %#ok<AGROW>
        entries{end + 1} = ones(numFrames, 1); %#ok<AGROW>
    end
    for trial = 1 : constants.numTrials
        for joint = 1 : numJoints
            momentColumn = (trial - 1) * numJoints + joint;
            for muscle = 1 : numMuscles
                column = (trial - 1) * numMuscles + muscle;
                rows{end + 1} = uOffset + numActivations + ...
                    (momentColumn - 1) * numFrames + frames; %#ok<AGROW>
                cols{end + 1} = zOffset + (column - 1) * 2 * numFrames + ...
                    numFrames + frames; %#ok<AGROW>
                entries{end + 1} = constants.momentArms{trial, joint}( ...
                    :, muscle) * maxForceCosPennation(muscle); %#ok<AGROW>
            end
        end
    end
    uOffset = uOffset + numActivations + numMoments;
    zOffset = zOffset + 2 * numFrames * layout.numColumns;
end
outputMap = sparse(vertcat(rows{:}), vertcat(cols{:}), ...
    vertcat(entries{:}), uOffset, numZ);
end

% The outputs of every column (MX), in the order of z
function z = evaluateColumns(columns, q)
blocks = cell(numel(columns.groups), 1);
order = cell(numel(columns.groups), 1);
for i = 1 : numel(columns.groups)
    group = columns.groups{i};
    blocks{i} = vec(group.valueFcn(selectBlock(q, group.qIndices), ...
        group.parameters{:}));
    order{i} = group.zIndices(:);
end
z = permuteBlocks(vertcat(blocks{:}), vertcat(order{:}));
end

% (dz/dq)' * weights (MX), in the order of q
function columnWeights = evaluateColumnsVjp(columns, q, weights)
blocks = cell(numel(columns.groups), 1);
order = cell(numel(columns.groups), 1);
for i = 1 : numel(columns.groups)
    group = columns.groups{i};
    blocks{i} = vec(group.vjpFcn(selectBlock(q, group.qIndices), ...
        group.parameters{:}, selectBlock(weights, group.zIndices)));
    order{i} = group.qIndices(:);
end
columnWeights = permuteBlocks(vertcat(blocks{:}), vertcat(order{:}));
end

function block = selectBlock(vector, indices)
block = reshape(vector(indices(:)), size(indices, 1), size(indices, 2));
end

% Stacked group blocks hold the entries at positions order; every
% position appears exactly once
function vector = permuteBlocks(stacked, order)
inverse = zeros(numel(order), 1);
inverse(order) = 1 : numel(order);
vector = stacked(inverse);
end

% Row and column indices of each group's dense Jacobian and Hessian
% blocks in the block-diagonal stage matrices
function columns = addSparseIndices(columns)
for i = 1 : numel(columns.groups)
    group = columns.groups{i};
    [numInputs, numGroupColumns] = size(group.qIndices);
    numOutputs = size(group.zIndices, 1);
    group.jacobianRows = repmat(reshape(group.zIndices, numOutputs, 1, ...
        numGroupColumns), 1, numInputs, 1);
    group.jacobianColumns = repmat(reshape(group.qIndices, 1, ...
        numInputs, numGroupColumns), numOutputs, 1, 1);
    group.hessianRows = repmat(reshape(group.qIndices, numInputs, 1, ...
        numGroupColumns), 1, numInputs, 1);
    group.hessianColumns = repmat(reshape(group.qIndices, 1, ...
        numInputs, numGroupColumns), numInputs, 1, 1);
    columns.groups{i} = group;
end
end

% calcTrackingCostTerm and calcDeviationCostTerm zero NaN elements. Those
% come from NaN in the fixed experimental data (or from an empty error
% center element, which parses as NaN), so they are NaN at any design
% variables and are dropped here
function residual = removeNanResiduals(residual, x, u, stageValuesFn, ...
    initialValues)
residualFn = casadi.Function('mtpResidual', {x, u}, {residual});
initialResidual = full(residualFn(initialValues(:), ...
    stageValuesFn(initialValues(:))));
isValid = ~isnan(initialResidual);
if ~all(isValid)
    residual = residual(find(isValid)); %#ok<FNDSB>
end
end

% Line searches ask for the cost alone, which skips the gradient
function [cost, grad] = evalCostAndGradient(costFn, costAndGradientFn, ...
    values)
if nargout < 2
    cost = full(costFn(values(:)));
    return
end
[costOut, gradOut] = costAndGradientFn(values(:));
cost = full(costOut);
grad = reshape(full(gradOut), size(values));
end

% fmincon's nonlinear constraint function with gradients: the constraint
% gradient is [numDesignVariables x numConstraints]
function [c, ceq, gc, gceq] = evalConstraints(constraintFn, values)
[cOut, jacobianOut] = constraintFn(values(:));
c = full(cOut);
gc = sparse(jacobianOut).';
ceq = [];
gceq = [];
end

% Hessian of the Lagrangian, from the stage derivatives (see the top of
% this file); the linear constraints have no curvature. Kept sparse
% because fmincon's interior-point algorithm exploits sparsity directly.
function hessian = evalLagrangianHessian(stages, values, lambdaStruct)
values = values(:);
columns = stages.columns;
outputMap = stages.outputMap;
[q, qJacobian] = stages.columnInputsJacobianFn(values);
q = full(q);
qJacobian = sparse(qJacobian);
numGroups = numel(columns.groups);
z = zeros(columns.numZ, 1);
[rows, cols, entries] = deal(cell(numGroups, 1));
for i = 1 : numGroups
    group = columns.groups{i};
    [groupZ, groupJacobian] = group.jacobianFcn(q(group.qIndices), ...
        group.parameters{:});
    z(group.zIndices) = full(groupZ);
    rows{i} = group.jacobianRows(:);
    cols{i} = group.jacobianColumns(:);
    entries{i} = reshape(full(groupJacobian), [], 1);
end
zJacobian = sparse(vertcat(rows{:}), vertcat(cols{:}), ...
    vertcat(entries{:}), columns.numZ, columns.numQ);
u = outputMap * z;
[residual, residualJacobianX, residualJacobianU] = ...
    stages.residualJacobianFn(values, u);
residual = full(residual);
residualJacobianX = sparse(residualJacobianX);
residualJacobianU = sparse(residualJacobianU);
zWeights = outputMap.' * (residualJacobianU.' * residual);
qWeights = zJacobian.' * zWeights;
[curvatureXX, curvatureXU, curvatureUU] = ...
    stages.residualCurvatureFn(values, u, residual, qWeights);
for i = 1 : numGroups
    group = columns.groups{i};
    groupHessian = group.hessianFcn(q(group.qIndices), ...
        group.parameters{:}, zWeights(group.zIndices));
    rows{i} = group.hessianRows(:);
    cols{i} = group.hessianColumns(:);
    entries{i} = reshape(full(groupHessian), [], 1);
end
columnCurvature = sparse(vertcat(rows{:}), vertcat(cols{:}), ...
    vertcat(entries{:}), columns.numQ, columns.numQ);
uByX = outputMap * (zJacobian * qJacobian);
jacobian = residualJacobianX + residualJacobianU * uByX;
mixed = sparse(curvatureXU) * uByX;
residualCurvature = sparse(curvatureXX) + mixed + mixed.' + ...
    uByX.' * sparse(curvatureUU) * uByX + ...
    qJacobian.' * columnCurvature * qJacobian;
hessian = 2 * (jacobian.' * jacobian + residualCurvature);
if ~isempty(lambdaStruct.ineqnonlin)
    hessian = hessian + sparse(stages.constraintCurvatureFn(values, ...
        lambdaStruct.ineqnonlin));
end
end
