% This function is part of the NMSM Pipeline, see file for full license.
%
% Builds the 'magnitude' synergy weight normalization constraint
%
%   ceq_i = sum_m weights(i, m)^2 - target_i = 0
%
% Every weight enters exactly one ceq_i, so the constraint, its Jacobian
% and its Hessian are known in closed form and are built in MATLAB rather
% than symbolically.
%
% (struct, Array of number, number) -> (struct)
% constraint.evaluate(x) -> [ceq, gceq], gceq is (numDesignVariables x numCeq)
% constraint.hessian(lambda) -> sparse Hessian of lambda' * ceq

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

function constraint = prepareNcpWeightMagnitudeConstraint(inputs, ...
    normalizationTarget, numDesignVariables)
weightIndices = findConstrainedWeightIndices(inputs);
target = normalizationTarget(1:length(weightIndices));
constraint.evaluate = @(values) evalConstraint(values, weightIndices, ...
    target);
constraint.hessian = @(lambda) makeConstraintHessian(weightIndices, ...
    lambda, numDesignVariables);
end

% Design variable indices of the weights in each normalization-constrained
% synergy. Under bilateral symmetry only the first group's synergies are
% constrained, and its weights are the leading design variables, so the
% design variable index equals the fullValues index in both cases.
% (struct) -> (Array of cell)
function weightIndices = findConstrainedWeightIndices(inputs)
if inputs.enforce_bilateral_symmetry
    constrainedGroups = inputs.synergyGroups(1);
else
    constrainedGroups = inputs.synergyGroups;
end
numConstraints = sum(cellfun(@(group) group.numSynergies, ...
    constrainedGroups));
weightIndices = cell(1, numConstraints);
index = 1;
constraint = 1;
for i = 1:length(constrainedGroups)
    numMuscleGroup = length(constrainedGroups{i}.muscleNames);
    for j = 1:constrainedGroups{i}.numSynergies
        weightIndices{constraint} = (index : index + numMuscleGroup - 1).';
        index = index + numMuscleGroup;
        constraint = constraint + 1;
    end
end
end

% Sum_i lambda_i * d2(ceq_i)/dx2 = 2 * lambda_i on the diagonal entries
% belonging to synergy i, since the index sets are disjoint.
% (Array of cell, Array of number, number) -> (Array of number)
function constraintHessian = makeConstraintHessian(weightIndices, ...
    lambda, numDesignVariables)
diagonal = zeros(numDesignVariables, 1);
for i = 1:length(weightIndices)
    diagonal(weightIndices{i}) = 2 * lambda(i);
end
constraintHessian = spdiags(diagonal, 0, numDesignVariables, ...
    numDesignVariables);
end

function [ceq, gceq] = evalConstraint(values, weightIndices, target)
numConstraints = length(weightIndices);
ceq = zeros(numConstraints, 1);
rows = cell(1, numConstraints);
columns = cell(1, numConstraints);
entries = cell(1, numConstraints);
for i = 1:numConstraints
    synergyWeights = values(weightIndices{i});
    ceq(i) = sum(synergyWeights .^ 2) - target(i);
    rows{i} = weightIndices{i};
    columns{i} = repmat(i, length(synergyWeights), 1);
    entries{i} = 2 * synergyWeights;
end
% fmincon expects transposed (numDesignVariables x numConstraints) Jacobian
gceq = sparse(vertcat(rows{:}), vertcat(columns{:}), vertcat(entries{:}), ...
    length(values), numConstraints);
end
