% This function is part of the NMSM Pipeline, see file for full license.
%
% This function runs fmincon for Neural Control Personalization, preparing
% any necessary options and constraints for the optimizer. 
%
% The optional app is the GUI's run window. When one is given, its
% CancelOptimizationGui method is installed as fmincon's OutputFcn so the
% Cancel button can stop the solver, the same way MuscleTendonPersonalization
% and GroundContactPersonalization hook their run windows in. A scripted run
% passes no app and gets no OutputFcn at all.
%
% (Array of double, struct, struct, App) -> (Array of double)
% Runs fmincon optimization for Neural Control Personalization. 

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Claire V. Hammond, Spencer Williams, Xuanning liu            %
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

function finalValues = computeNeuralControlOptimization(initialValuesLong, ...
    inputs, params, app)
[initWeights, ~, ~] = findSynergyWeightsAndCommands(initialValuesLong, inputs);
initialValues = initialValuesLong;
if ~inputs.optimize_synergy_vectors
    initialValues(1:length(inputs.fixedSynergyVectorFlat)) = [];
elseif inputs.enforce_bilateral_symmetry
    initialValues(1:inputs.numWeightsPerGroup(1)) = [];
end
numDesignVariables = length(initialValues);
[synergyWeightEquations, synergyWeightSums, lowerBounds, upperbounds] = ...
    makeConstraints(inputs, numDesignVariables, initWeights);
optimizerOptions = prepareOptimizerOptions(params, app);
% Cancel button that stops fmincon early and saves the current result.
% cancelCleanup guarantees the window is closed on any exit from this
% function (normal return, error, or Ctrl+C).
[optimizerOptions, cancelCleanup] = addOptimizationCancelButton( ...
    optimizerOptions, params.maxIterations, "Optimizing NCP", app);

% Weight normalization: none when the weights are fixed (not design
% variables), linear equalities for 'sum', nonlinear equalities for
% 'magnitude'
normalizationTarget = [];
if inputs.optimize_synergy_vectors
    if strcmpi(inputs.synergy_vector_normalization_method, 'magnitude')
        normalizationTarget = sum(initWeights.^2, 2);   % (numSynergies x 1)
    elseif ~strcmpi(inputs.synergy_vector_normalization_method, 'sum')
        error('Unknown normalization method: %s', ...
            inputs.synergy_vector_normalization_method);
    end
end
constraints = prepareNonlinearConstraints(inputs, numDesignVariables, ...
    normalizationTarget);

if params.useCasadi
    derivatives = prepareNcpCasadiDerivatives(inputs, params, ...
        numDesignVariables, constraints);
    optimizerOptions = applyCasadiOptimizerOptions(optimizerOptions, ...
        derivatives);
    costFunction = derivatives.costFcn;
    nonlinearConstraintFunction = derivatives.constraintFcn;
else
    costFunction = @(values) computeNeuralControlCostFunction(values, ...
        inputs, params);
    if ~isempty(constraints.fcn)
        % Closed-form constraint Jacobian; the objective gradient is still
        % estimated by finite differences
        optimizerOptions.SpecifyConstraintGradient = true;
        nonlinearConstraintFunction = constraints.fcn;
    else
        nonlinearConstraintFunction = [];
    end
end
initialValues = moveOffLowerBounds(initialValues, lowerBounds, ...
    optimizerOptions);
finalValues = fmincon(costFunction, initialValues, [], [], ...
    synergyWeightEquations, synergyWeightSums, lowerBounds, upperbounds, ...
    nonlinearConstraintFunction, optimizerOptions);
if ~inputs.optimize_synergy_vectors
    finalValues = [inputs.fixedSynergyVectorFlat; finalValues];
elseif inputs.enforce_bilateral_symmetry
    weightsVariables = finalValues(1:inputs.numWeightsPerGroup(1));
    finalValues = [weightsVariables; finalValues];
end
end

% fmincon's interior-point algorithm moves every start value that sits on
% a bound to 0.99 away from it. NNMF weights have many exact zeros, so that
% replaces the initial guess with a very different start. Values only 0.01
% inside the bound (IPOPT's default bound push) are kept as they are.
% (Array of number, Array of number, struct) -> (Array of number)
function values = moveOffLowerBounds(values, lowerBounds, optimizerOptions)
if ~strcmpi(optimizerOptions.Algorithm, 'interior-point')
    return
end
onBound = values <= lowerBounds;
values(onBound) = lowerBounds(onBound) + ...
    0.01 * max(1, abs(lowerBounds(onBound)));
end

% Generate constraints for synergy weight vectors and design variable lower
% bounds
function [synergyWeightEquations, synergyWeightSums, lowerBounds, upperBounds] = ...
    makeConstraints(inputs, numDesignVariables, initWeights)

if ~inputs.optimize_synergy_vectors
    % weights are fixed, so they are not design variables and there is
    % nothing to normalize
    synergyWeightEquations = [];
    synergyWeightSums      = [];
elseif strcmpi(inputs.synergy_vector_normalization_method, 'sum')
    if inputs.enforce_bilateral_symmetry
        activeGroups = inputs.synergyGroups(1);
        activeWeights = initWeights(1:inputs.synergyGroups{1}.numSynergies, ...
                                    1:length(inputs.synergyGroups{1}.muscleNames));
    else
        activeGroups  = inputs.synergyGroups;
        activeWeights = initWeights;
    end

    numActiveRows = sum(cellfun(@(g) g.numSynergies, activeGroups));
    synergyWeightEquations = zeros(numActiveRows, numDesignVariables);
    synergyWeightSums = sum(activeWeights, 2);
    row = 1; 
    column = 1;
    for i = 1:length(activeGroups)
        nSyn = activeGroups{i}.numSynergies;
        nMus = length(activeGroups{i}.muscleNames);
        for j = 1:nSyn
            synergyWeightEquations(row, column:column + nMus - 1) = 1;
            row = row + 1;
            column = column + nMus;
        end
    end
else
    % magnitude: nonlinear constraints handle normalization, 
    % no linear constraints needed
    synergyWeightEquations = [];
    synergyWeightSums      = [];
end
lowerBounds = zeros(numDesignVariables, 1);
upperBounds = inf(numDesignVariables, 1);
end

% The 'magnitude' weight normalization constraint (when
% normalizationTarget is given) with its closed-form Jacobian and Hessian,
% shared by the CasADi and finite-difference paths
% (struct, number, Array of number) -> (struct)
function constraints = prepareNonlinearConstraints(inputs, ...
    numDesignVariables, normalizationTarget)
if isempty(normalizationTarget)
    constraints.fcn = [];
    constraints.hessian = @(values, lambdaStruct) ...
        sparse(numDesignVariables, numDesignVariables);
    return
end
magnitude = prepareNcpWeightMagnitudeConstraint(inputs, ...
    normalizationTarget, numDesignVariables);
constraints.fcn = @(values) evaluateNonlinearConstraints(values, ...
    magnitude);
constraints.hessian = @(values, lambdaStruct) ...
    magnitude.hessian(lambdaStruct.eqnonlin);
end

function [c, ceq, gc, gceq] = evaluateNonlinearConstraints(values, ...
    magnitude)
c = [];
gc = [];
[ceq, gceq] = magnitude.evaluate(values);
end

% Set optimizer options from params struct
function optimizerOptions = prepareOptimizerOptions(params, app)
optimizerOptions = optimoptions('fmincon', 'UseParallel',true);
optimizerOptions.DiffMinChange = params.diffMinChange;
optimizerOptions.OptimalityTolerance = params.optimalityTolerance;
optimizerOptions.FunctionTolerance = params.functionTolerance;
optimizerOptions.StepTolerance = params.stepTolerance;
optimizerOptions.MaxFunctionEvaluations = params.maxFunctionEvaluations;
optimizerOptions.MaxIterations = params.maxIterations;
optimizerOptions.Algorithm = params.algorithm;
optimizerOptions.FiniteDifferenceType = params.finiteDifferenceType;
optimizerOptions.Display = valueOrAlternate(params, ...
    'display','iter');
% Lets the GUI's Cancel button stop the solver. The OutputFcn runs on the
% client, so unlike the cost function this closure is not shipped to the
% parallel workers.
if ~isempty(app) && ismethod(app, "CancelOptimizationGui")
    optimizerOptions.OutputFcn = @(x, optimValues, state) ...
        app.CancelOptimizationGui(x, optimValues, state);
end
end


function optimizerOptions = applyCasadiOptimizerOptions(optimizerOptions, ...
    derivatives)
% interior-point is required to accept a user-supplied HessianFcn
if ~strcmpi(optimizerOptions.Algorithm, 'interior-point')
    fprintf(['NCP: use_casadi requires the interior-point algorithm ' ...
        '(for exact Hessian support); overriding configured algorithm ' ...
        '"%s".\n'], optimizerOptions.Algorithm);
end
optimizerOptions.Algorithm = 'interior-point';
optimizerOptions.SpecifyObjectiveGradient = true;
optimizerOptions.SpecifyConstraintGradient = true;
optimizerOptions.HessianFcn = derivatives.hessianFcn;
% UseParallel only affects finite-difference gradient
optimizerOptions.UseParallel = false;
end
