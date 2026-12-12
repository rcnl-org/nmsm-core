% This function is part of the NMSM Pipeline, see file for full license.
%
% Builds the CasADi symbolic cost/constraint graph ONCE for one MTP
% optimization round (task) and compiles casadi.Function objects for the
% exact cost/gradient, constraint/Jacobian, and Hessian of the Lagrangian.
% Returns plain MATLAB closures ready for fmincon's GradObj/GradConstr/
% HessFcn options (interior-point algorithm required). Mirrors
% prepareNcpCasadiDerivatives.
%
% The graph is rebuilt for every round because the included design
% variables, cost terms, bounds, deviation targets and the fiber and
% tendon slack lengths (updated after each round) all change between
% rounds.
%
% The objective Hessian is assembled from first-order derivatives of the
% residual (every MTP cost term is a sum of squares), as in NCP; the result
% is exact, not a Gauss-Newton approximation.
%
% computeMuscleTendonRoundOptimization uses
% prepareMtpCasadiMappedDerivatives, which returns the same derivatives
% from per-column Functions and sets up many times faster. This single
% flat graph is kept as the reference it is checked against and as a
% fallback.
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

function derivatives = prepareMtpCasadiDerivatives(initialValues, ...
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

% SX rather than MX. SX differentiates the scalarized graph directly
numDesignVariables = numel(initialValues);
x = SX.sym('x', numDesignVariables);
values = makeMtpValuesAsStruct(x.', primaryValues, isIncluded, inputs);
constants = prepareCasadiMtpConstants(inputs, primaryValues, ...
    isIncluded, lowerBounds, upperBounds);
[modeledValues, synxModeledValues] = calcCasadiMtpModeledValues( ...
    values, inputs, constants);
residual = calcCasadiMtpCost(values, synxModeledValues, ...
    modeledValues, inputs, params, constants);
residual = removeNanResiduals(SX(residual), x, initialValues);
objective = residual.' * residual;
constraints = SX(calcCasadiMtpConstraints( ...
    modeledValues.normalizedFiberLength, constants));

costFn = Function('mtpCost', {x}, {objective});
costAndGradientFn = Function('mtpCostAndGradient', {x}, ...
    {objective, gradient(objective, x)});
constraintFn = Function('mtpConstraints', {x}, ...
    {constraints, jacobian(constraints, x)});
derivatives.costFcn = @(values) evalCostAndGradient(costFn, ...
    costAndGradientFn, values);
derivatives.constraintFcn = @(values) evalConstraints(constraintFn, ...
    values);
derivatives.hessianFcn = [];

% The Hessian is most of the setup time (the residual Jacobian above
% all), so it is only built when the algorithm uses it
if includeHessian
    % With r the stacked scaled residual and J its Jacobian, f = r'r has
    % Hessian 2 * (J'J + sum_k r_k * d2(r_k)/dx2); the second term is
    % hessian(w'*r, x) evaluated at w = r. Building those two pieces costs
    % a first-order Jacobian plus the Hessian of a weighted sum, which are
    % cheaper to construct and evaluate than hessian(r'r, x)
    residualJacobianFn = Function('mtpResidualJacobian', {x}, ...
        {residual, jacobian(residual, x)});
    residualWeights = SX.sym('residualWeights', residual.size1());
    residualCurvatureFn = Function('mtpResidualCurvature', ...
        {x, residualWeights}, {hessian(residualWeights.' * residual, x)});
    constraintMultipliers = SX.sym('constraintMultipliers', ...
        constraints.size1());
    constraintCurvatureFn = Function('mtpConstraintCurvature', ...
        {x, constraintMultipliers}, ...
        {hessian(constraintMultipliers.' * constraints, x)});
    derivatives.hessianFcn = @(values, lambdaStruct) ...
        evalLagrangianHessian(residualJacobianFn, residualCurvatureFn, ...
        constraintCurvatureFn, values, lambdaStruct);
end
fprintf('CasADi setup done! Time=%.2fs\n', toc(setupTic));
end

% calcTrackingCostTerm and calcDeviationCostTerm zero NaN elements. Those
% come from NaN in the fixed experimental data (or from an empty error
% center element, which parses as NaN), so they are NaN at any design
% variables and are dropped here
function residual = removeNanResiduals(residual, x, initialValues)
residualFn = casadi.Function('mtpResidual', {x}, {residual});
initialResidual = full(residualFn(initialValues(:)));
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

% Hessian of the Lagrangian; the linear constraints have no curvature.
% Kept sparse because fmincon's interior-point algorithm exploits sparsity
% directly instead of factorizing a dense matrix.
function hessian = evalLagrangianHessian(residualJacobianFn, ...
    residualCurvatureFn, constraintCurvatureFn, values, lambdaStruct)
values = values(:);
[residualValue, jacobianValue] = residualJacobianFn(values);
residualValue = full(residualValue);
jacobianValue = sparse(jacobianValue);
hessian = 2 * (jacobianValue.' * jacobianValue + ...
    sparse(residualCurvatureFn(values, residualValue)));
if ~isempty(lambdaStruct.ineqnonlin)
    hessian = hessian + sparse(constraintCurvatureFn(values, ...
        lambdaStruct.ineqnonlin));
end
end
