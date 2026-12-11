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
    derivatives = prepareMtpCasadiDerivatives(initialValues, ...
        primaryValues, isIncluded, lowerBounds, upperBounds, inputs, ...
        params);
    optimizerOptions = applyCasadiOptimizerOptions(optimizerOptions, ...
        derivatives);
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

% Exact derivatives from CasADi (see prepareMtpCasadiDerivatives), as in
% NCP's computeNeuralControlOptimization. optimizerOptions is an optimset
% struct, so the legacy option names are used.
function optimizerOptions = applyCasadiOptimizerOptions(optimizerOptions, ...
    derivatives)
% interior-point is required to accept a user-supplied Hessian
if ~strcmpi(optimizerOptions.Algorithm, 'interior-point')
    fprintf(['MTP: use_casadi requires the interior-point algorithm ' ...
        '(for exact Hessian support); overriding configured algorithm ' ...
        '"%s".\n'], optimizerOptions.Algorithm);
end
optimizerOptions.Algorithm = 'interior-point';
optimizerOptions.GradObj = 'on';
optimizerOptions.GradConstr = 'on';
optimizerOptions.Hessian = 'user-supplied';
optimizerOptions.HessFcn = derivatives.hessianFcn;
% UseParallel only affects finite-difference gradients
optimizerOptions.UseParallel = false;
end