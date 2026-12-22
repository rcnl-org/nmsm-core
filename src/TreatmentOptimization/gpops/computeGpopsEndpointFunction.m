% This function is part of the NMSM Pipeline, see file for full license.
%
% This function computes the terminal constraint (if any), and total cost
% function objective for gpops treatment optimization.
%
% (struct) -> (struct)
%

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Claire V. Hammond                                            %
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

function output = computeGpopsEndpointFunction(setup)
    setup.phase.state = [setup.phase.initialstate; setup.phase.finalstate];
    setup.phase.time = [setup.phase.initialtime; setup.phase.finaltime];
    setup.phase.control = ones(size(setup.phase.time,1),length(setup.auxdata.minControl));
    if isfield(setup, "parameter")
        setup.phase.parameter = setup.parameter;
    end
    % GPOPS perturbs every endpoint variable, including the integrals,
    % which do not change the modeled values. The last modeled values are
    % reused when the endpoint states, times, and parameters are the same.
    % Design Optimization is excluded because its user-defined functions
    % can change the problem itself.
    persistent lastEndpointKey lastValues lastModeledValues
    endpointKey = [setup.phase.initialstate(:); ...
        setup.phase.finalstate(:); setup.phase.initialtime; ...
        setup.phase.finaltime];
    if isfield(setup.phase, "parameter")
        endpointKey = [endpointKey; setup.phase.parameter(:)];
    end
    canReuse = ~strcmp(setup.auxdata.toolName, "DesignOptimization");
    if canReuse && isequal(endpointKey, lastEndpointKey)
        values = lastValues;
        modeledValues = lastModeledValues;
    else
        values = makeGpopsValuesAsStruct(setup.phase, setup.auxdata);
        if strcmp(setup.auxdata.toolName, "DesignOptimization")
            [setup.auxdata, values] = updateSystemFromUserDefinedFunctions(setup.auxdata, values);
        end
        % Built-in terminal and discrete terms never use the surrogate
        % model or muscle moments, so only muscle activations are found
        % unless a user-defined term could need them
        activationsOnly = ~hasEnabledUserDefinedTerm( ...
            setup.auxdata.terminal) && ...
            ~hasEnabledUserDefinedTerm(setup.auxdata.costTerms);
        modeledValues = calcSynergyBasedModeledValues(values, ...
            setup.auxdata, activationsOnly);
        modeledValues = calcTorqueBasedModeledValues(values, setup.auxdata, ...
            modeledValues);
        if canReuse
            lastEndpointKey = endpointKey;
            lastValues = values;
            lastModeledValues = modeledValues;
        end
    end
    counter = 0;
    if valueOrAlternate(setup.auxdata, 'calculatePropulsiveImpulse', false)
        modeledValues.propulsiveImpulse = setup.phase.integral( ...
            end - length(setup.auxdata.contactSurfaces) + 1 : end);
        counter = counter + length(setup.auxdata.contactSurfaces);
    end
    if valueOrAlternate(setup.auxdata, 'calculateBrakingImpulse', false)
        modeledValues.brakingImpulse = setup.phase.integral( ...
            end - length(setup.auxdata.contactSurfaces) - counter + 1 : end - counter);
        counter = counter + length(setup.auxdata.contactSurfaces);
    end
    if valueOrAlternate(setup.auxdata, 'calculateMetabolicCost', false)
        modeledValues.metabolicCost = setup.phase.integral(end - counter);
    end

persistent constraintTermCalculations, persistent allowedConstraintTypes;
% Terms updated with cached indices are kept between calls (see
% haveSameTerms)
persistent cachedTerminalTerms cachedDiscreteCostTerms
if isempty(allowedConstraintTypes)
    [constraintTermCalculations, allowedConstraintTypes] = ...
        generateConstraintTermStruct("terminal", ...
        setup.auxdata.controllerTypes, setup.auxdata.toolName);
end
if haveSameTerms(cachedTerminalTerms, setup.auxdata.terminal)
    setup.auxdata.terminal = cachedTerminalTerms;
end
[event, setup.auxdata.terminal] = ...
    calcGpopsConstraint(setup.auxdata.terminal, ...
    constraintTermCalculations, allowedConstraintTypes, values, ...
    modeledValues, setup.auxdata);
cachedTerminalTerms = setup.auxdata.terminal;
if ~isempty(event)
    output.eventgroup.event = event;
end

persistent costTermCalculations, persistent allowedCostTypes;
if isempty(allowedCostTypes)
    [costTermCalculations, allowedCostTypes] = ...
        generateCostTermStruct("discrete", setup.auxdata.controllerTypes, setup.auxdata.toolName);
end
if haveSameTerms(cachedDiscreteCostTerms, setup.auxdata.costTerms)
    setup.auxdata.costTerms = cachedDiscreteCostTerms;
end
[discrete, discreteAuxdata] = calcTreatmentOptimizationCost( ...
    costTermCalculations, allowedCostTypes, values, modeledValues, setup.auxdata);
cachedDiscreteCostTerms = discreteAuxdata.costTerms;
discreteObjective = sum(discrete) / length(discrete);
if isnan(discreteObjective); discreteObjective = 0; end


if isfield(setup.phase, "integral") && ~any(isnan(setup.phase.integral)) && ~isempty(setup.phase.integral)
    integral = setup.phase.integral;
    if valueOrAlternate(setup.auxdata, 'calculateMetabolicCost', false)
        integral = integral(1:end-1);
    end
    if valueOrAlternate(setup.auxdata, 'calculateBrakingImpulse', false)
        for i = 1:length(setup.auxdata.contactSurfaces)
            integral = integral(1:end-1);
        end
    end
    if valueOrAlternate(setup.auxdata, 'calculatePropulsiveImpulse', false)
        for i = 1:length(setup.auxdata.contactSurfaces)
            integral = integral(1:end-1);
        end
    end
    if isempty(integral)
        continuousObjective = 0;
    else
        if setup.auxdata.normalizeCostByType
            continuousObjective = normalizeCostByType( ...
                setup.auxdata.costTerms, allowedCostTypes, integral);
        else
            continuousObjective = sum(integral) / length(integral);
        end
    end
else
    continuousObjective = 0;
end

output.objective = continuousObjective + discreteObjective;
end

function hasTerm = hasEnabledUserDefinedTerm(terms)
hasTerm = false;
for i = 1 : length(terms)
    if terms{i}.isEnabled && strcmp(terms{i}.type, "user_defined")
        hasTerm = true;
        return
    end
end
end

function continuousObjective = normalizeCostByType(costTerms, ...
    allowedCostTypes, integral)
persistent termCounts, persistent numUnique;
if isempty(termCounts)
    isEnabled = cellfun(@(x) x.isEnabled, costTerms);
    if isempty(allowedCostTypes)
        isAllowed = isEnabled;
    else
        isAllowed = cellfun(@(x) ~ismember(x.type, allowedCostTypes) ...
            || (strcmpi(x.type, "user_defined") && ...
            strcmpi(x.cost_term_type, "continuous")), ...
            costTerms);
    end
    
    termNames = string(cellfun(@(x) x.type, costTerms, ...
        'UniformOutput', false));
    includedTermNames = termNames(isEnabled & isAllowed);
    termCounts = grouptransform(includedTermNames', includedTermNames', ...
        @numel)';
    numUnique = length(unique(includedTermNames));
end
continuousObjective = sum(integral ./ termCounts) / numUnique;
end
