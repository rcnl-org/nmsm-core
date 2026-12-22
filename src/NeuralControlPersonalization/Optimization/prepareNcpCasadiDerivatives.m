% This function is part of the NMSM Pipeline, see file for full license.
%
% Builds the CasADi symbolic cost/constraint graph ONCE for the current
% NCP problem and compiles casadi.Function objects for exact
% cost/gradient, constraint/Jacobian, and the Hessian of the Lagrangian.
% Returns plain MATLAB closures ready for fmincon's
% SpecifyObjectiveGradient/SpecifyConstraintGradient/HessianFcn options
% (interior-point algorithm required).
%
% The objective Hessian is assembled from first-order derivatives of the
% residual rather than from a full second-order graph (see below); the
% result is exact, not a Gauss-Newton approximation. The nonlinear
% constraint (weight magnitude normalization) has a closed-form Jacobian
% and Hessian formed in MATLAB, see prepareNcpWeightMagnitudeConstraint.
%
% constraints: from computeNeuralControlOptimization, with
%   constraints.fcn      [] or @(x) -> [c, ceq, gc, gceq]
%   constraints.hessian  @(x, lambdaStruct) -> Hessian of the constraint
%                        part of the Lagrangian (zero when there are none;
%                        linear constraints contribute no curvature)
%
% (struct, struct, number, struct) -> (struct)

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Xuanning Liu                                                 %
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

function derivatives = prepareNcpCasadiDerivatives(inputs, params, ...
    numDesignVariables, constraints)
fprintf('Setting up CasADi ...\n');
setupTic = tic;
import casadi.*

% SX rather than MX. SX differentiates the scalarized graph directly
x = SX.sym('x', numDesignVariables);

if ~inputs.optimize_synergy_vectors
    fullValues = [inputs.fixedSynergyVectorFlat; x];
elseif inputs.enforce_bilateral_symmetry
    weightsPart = x(1:inputs.numWeightsPerGroup(1));
    fullValues = [weightsPart; x];
else
    fullValues = x;
end

[objective, residual] = calcCasadiNcpCost(fullValues, inputs, params);

costAndGradientFn = Function('ncpCostAndGradient', {x}, ...
    {objective, gradient(objective, x)});

% Every cost term is a sum of squares, so with r the stacked scaled
% residual and J its Jacobian,
%
%   f = r'r   =>   d2f/dx2 = 2 * (J'J + sum_k r_k * d2(r_k)/dx2)
%
% and the second term is hessian(lambda'*r, x) evaluated at lambda = r.
% Building those two pieces costs a first-order Jacobian plus the Hessian
% of a bilinear form, which are cheaper to construct and evaluate
residualJacobianFn = Function('ncpResidualJacobian', {x}, ...
    {residual, jacobian(residual, x)});
residualWeights = SX.sym('residualWeights', residual.size1());
% x stays an input because the curvature term is only independent of it
% while every residual is bilinear in (weights, commands)
residualCurvatureFn = Function('ncpResidualCurvature', ...
    {x, residualWeights}, {hessian(residualWeights.' * residual, x)});

derivatives.costFcn = @(values) evalCostAndGradient( ...
    costAndGradientFn, values);
objectiveHessianFcn = @(values) evalObjectiveHessian( ...
    residualJacobianFn, residualCurvatureFn, values);

% The constraints are built in MATLAB rather than CasADi, which keeps the
% weight->activation subgraph out of the Hessian
derivatives.constraintFcn = constraints.fcn;
derivatives.hessianFcn = @(values, lambdaStruct) ...
    objectiveHessianFcn(values) + constraints.hessian(values, lambdaStruct);
fprintf('CasADi setup done! Time=%.2fs\n', toc(setupTic));
end

function [cost, grad] = evalCostAndGradient(fn, values)
[costOut, gradOut] = fn(values);
cost = full(costOut);
grad = full(gradOut);
end

% d2f/dx2 = 2 * (J'J + sum_k r_k * d2(r_k)/dx2) for f = r'r. Kept sparse
% because fmincon's interior-point algorithm exploits sparsity directly
% instead of factorizing a dense matrix.
% (casadi.Function, casadi.Function, Array of number) -> (Array of number)
function objectiveHessian = evalObjectiveHessian(residualJacobianFn, ...
    residualCurvatureFn, values)
[residualValue, jacobianValue] = residualJacobianFn(values);
residualValue = full(residualValue);
jacobianValue = sparse(jacobianValue);
objectiveHessian = 2 * (jacobianValue.' * jacobianValue + ...
    sparse(residualCurvatureFn(values, residualValue)));
end

