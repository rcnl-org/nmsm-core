% This function is part of the NMSM Pipeline, see file for full license.
%
% This function runs fmincon for MuscleTendonPersonalization with settings
% controlled by the input params.
%
% (Array of number, struct, struct) -> (Array of number)
% returns the optimized values from Muscle Tendon optimization round

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Claire V. Hammond, Marleny Vega                              %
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

function optimizedValues = computeMuscleTendonRoundOptimization( ...
    initialValues, primaryValues, isIncluded, lowerBounds, upperBounds, ...
    inputs, params, optimizerOptions, A, b, app)
if nargin < 11
    app = [];
end
[optimizerOptions, cancelCleanup] = addOptimizationCancelButton( ...
    optimizerOptions, optimizerOptions.MaxIter, ...
    "Optimizing Muscle Tendon Personalization", app);
if isfield(params, "useCasadi") && params.useCasadi
    algorithm = chooseCasadiAlgorithm(params, inputs);
    % sqp approximates the Hessian itself, so it is only built for
    % interior-point
    derivatives = prepareMtpCasadiDerivatives(initialValues, ...
        primaryValues, isIncluded, lowerBounds, upperBounds, inputs, ...
        params, algorithm == "interior-point");
    optimizerOptions = applyCasadiOptimizerOptions(optimizerOptions, ...
        derivatives, algorithm, params);
    costFunction = derivatives.costFcn;
    nonlinearConstraintFunction = derivatives.constraintFcn;
else
    costFunction = @(values)computeMuscleTendonCostFunction( ...
        values, primaryValues, isIncluded, inputs, params);
    nonlinearConstraintFunction = ...
        @(values)calcMuscleTendonNonLinearConstraints(values, ...
        primaryValues, isIncluded, inputs, params);
end
optimizedValues = fmincon(costFunction, initialValues, A, b, [], [], ...
    lowerBounds, upperBounds, nonlinearConstraintFunction, ...
    optimizerOptions);
end

% casadi_algorithm: "interior-point" (exact Hessian), "sqp" (exact
% gradients, quasi-Newton Hessian) or "auto". auto uses interior-point
% unless synergy extrapolation is enabled without excitation saturation.
% Synergy extrapolation lets excitations go negative, and activation
% dynamics clip the resulting neural activations at zero, so the problem
% is not smooth: no algorithm reaches a first-order optimum (all stop on
% step size), and interior-point stalls further from it than sqp. With
% use_excitation_saturation the problem is smooth and interior-point with
% the exact Hessian converges in far fewer iterations than sqp.
% (struct, struct) -> (string)
function algorithm = chooseCasadiAlgorithm(params, inputs)
algorithm = valueOrAlternate(params, "casadiAlgorithm", "auto");
algorithm = lower(string(algorithm));
if algorithm == "auto"
    if isfield(inputs, "synergyExtrapolation") && ...
            ~valueOrAlternate(inputs.synergyExtrapolation, ...
            "useExcitationSaturation", false)
        algorithm = "sqp";
    else
        algorithm = "interior-point";
    end
end
if ~any(algorithm == ["interior-point", "sqp"])
    error(['MTP: casadi_algorithm must be auto, interior-point or ' ...
        'sqp, not "%s".'], algorithm)
end
end

% Exact derivatives from CasADi (see prepareMtpCasadiDerivatives), as in
% NCP's computeNeuralControlOptimization. optimizerOptions is an optimset
% struct, so the legacy option names are used.
function optimizerOptions = applyCasadiOptimizerOptions(optimizerOptions, ...
    derivatives, algorithm, params)
fprintf('MTP: use_casadi with the %s algorithm.\n', algorithm);
optimizerOptions.Algorithm = char(algorithm);
optimizerOptions.GradObj = 'on';
optimizerOptions.GradConstr = 'on';
if algorithm == "interior-point"
    % interior-point is required to accept a user-supplied Hessian
    optimizerOptions.Hessian = 'user-supplied';
    optimizerOptions.HessFcn = derivatives.hessianFcn;
    % obj-and-constr scales by the gradients at the initial guess, which
    % with synergy extrapolation sits on hundreds of active linear
    % constraints. The objective is then scaled so far down that the
    % barrier dominates the merit function: the cost rises by several
    % times between iterations and the run hits the iteration limit.
    % Unscaled, it converged on every case tried, in fewer iterations.
    if ~isfield(params, "scaleProblem")
        optimizerOptions.ScaleProblem = 'none';
    end
end
% UseParallel only affects finite-difference gradients
optimizerOptions.UseParallel = false;
end