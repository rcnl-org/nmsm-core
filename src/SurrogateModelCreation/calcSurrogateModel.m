% This function is part of the NMSM Pipeline, see file for full license.
%
% This function uses symbolic polynomial expressions to approximate 
% muscle tendon lengths and moment arms
%
% Inputs:
% params.polynomialExpressionMuscleTendonLengths (1 x numberOfMuscles)
% params.polyninomialExpressionMomentArms (1 x numberOfMuscles)
% params.coefficients (1 x numberOfMuscles)
% params.dofsActuated (numberOfCoordinates x numberOfMuscles)
% jointAngles (1 x numberOfMuscles)
%
% (Symbol cell array, Symbol cell array, Number cell array, 
% Number cell array) -> (2D Number array, Number cell array)
%
% returns estimated muscle tendon lengths and moment arms 

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Marleny Vega, Spencer Williams                               %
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
% -----------------------------------------------------------------------

function [newMuscleTendonLengths, newMomentArms, ...
    newMuscleTendonVelocities] = calcSurrogateModel(inputs, jointAngles, ...
    jointVelocities)
persistent indexMatrix;
if isa(jointAngles{1}, 'casadi.MX')
    newMuscleTendonLengths = casadi.MX.zeros(size(jointAngles{1}, 1), ...
        size(jointAngles, 2));
    newMuscleTendonVelocities = casadi.MX.zeros(size(jointAngles{1}, 1),...
        size(jointAngles, 2));
    newMomentArms = casadi.MX.zeros(size(jointAngles{1}, 1), ...
        length(inputs.coordinateNames) * size(jointAngles, 2));
else
    newMuscleTendonLengths = zeros(size(jointAngles{1}, 1), ...
        size(jointAngles, 2));
    newMuscleTendonVelocities = zeros(size(jointAngles{1}, 1), ...
        size(jointAngles, 2));
    newMomentArms = zeros(size(jointAngles{1}, 1), ...
        length(inputs.coordinateNames), size(jointAngles, 2));
end
if isempty(indexMatrix)
    indexMatrix = cell(1, size(jointAngles, 2));
    for i = 1 : size(jointAngles, 2)
        indexMatrix{i} = zeros(0, 2);
        index = 1;
        for j = 1 : length(inputs.coordinateNames)
            for k = 1 : length(inputs.surrogateModelLabels{i})
                if strcmp(inputs.coordinateNamesStrings(j), inputs.surrogateModelLabels{i}(k))
                    indexMatrix{i}(end+1, :) = [j, index];
                    index = index + 1;
                end
            end
        end
    end
end
useMonomials = isfield(inputs, 'surrogateMonomials') && ...
    ~isa(jointAngles{1}, 'casadi.MX');
persistent groups
if useMonomials && isempty(groups)
    groups = makeSurrogateGroups(inputs.surrogateMonomials, indexMatrix);
end
groupedMomentArms = {};
if useMonomials
    [newMuscleTendonLengths, newMuscleTendonVelocities, ...
        groupedMomentArms] = evaluateSurrogateGroups(groups, ...
        jointAngles, jointVelocities, newMuscleTendonLengths, ...
        newMuscleTendonVelocities);
end
for i = 1 : size(jointAngles, 2)
    if useMonomials && ~isempty(groupedMomentArms{i})
        momentArms = groupedMomentArms{i};
    elseif useMonomials && ~isempty(inputs.surrogateMonomials{i})
        [newMuscleTendonLengths(:, i), newMuscleTendonVelocities(:, i), ...
            momentArms] = evaluateSurrogateMonomials( ...
            inputs.surrogateMonomials{i}, jointAngles{i}, jointVelocities{i});
    else
        [newMuscleTendonLengths(:, i), newMuscleTendonVelocities(:, i), ...
            momentArms] = inputs.surrogateMuscles{i}(jointAngles{i}, ...
            jointVelocities{i}, inputs.surrogateMusclesNumArgs);
    end
    for j = 1 : size(indexMatrix{i}, 1)
        if isa(jointAngles{1}, 'casadi.MX')
            newMomentArms(:, indexMatrix{i}(j, 1) + ...
                length(inputs.coordinateNames) * (i - 1)) = ...
                momentArms(:, indexMatrix{i}(j, 2));
        else
            newMomentArms(:, indexMatrix{i}(j, 1), i) = ...
                momentArms(:, indexMatrix{i}(j, 2));
        end
    end
end
end

% Muscles with the same polynomial terms of the same model coordinates
% share one table of term values, so each group needs one matrix product
% for the lengths and moment arms of all its muscles. Muscles that do not
% fit are left out and evaluated one at a time.
function groups = makeSurrogateGroups(monomials, indexMatrix)
keys = strings(1, length(monomials));
for i = 1 : length(monomials)
    if ~isempty(monomials{i}) && ...
            ~isempty(monomials{i}.derivativeCoefficients) && ...
            size(indexMatrix{i}, 1) == size(monomials{i}.exponents, 2)
        keys(i) = mat2str(monomials{i}.exponents) + "|" + ...
            mat2str(indexMatrix{i}(:, 1).');
    end
end
uniqueKeys = unique(keys(keys ~= ""));
groups = struct("members", {}, "exponents", {}, "coefficients", {});
for k = 1 : length(uniqueKeys)
    members = find(keys == uniqueKeys(k));
    groups(k).members = members;
    groups(k).exponents = monomials{members(1)}.exponents;
    groups(k).coefficients = cell2mat(cellfun(@(m) ...
        [m.coefficients, m.derivativeCoefficients], ...
        monomials(members), "UniformOutput", false));
end
end

function [lengths, velocities, momentArms] = evaluateSurrogateGroups( ...
    groups, jointAngles, jointVelocities, lengths, velocities)
momentArms = cell(1, length(jointAngles));
for k = 1 : length(groups)
    exponents = groups(k).exponents;
    numCoordinates = size(exponents, 2);
    angles = jointAngles{groups(k).members(1)};
    maxExponent = max(exponents(:));
    powerTable = angles(:, 1) .^ (0 : maxExponent);
    terms = powerTable(:, exponents(:, 1) + 1);
    for j = 2 : numCoordinates
        powerTable = angles(:, j) .^ (0 : maxExponent);
        terms = terms .* powerTable(:, exponents(:, j) + 1);
    end
    output = terms * groups(k).coefficients;
    for m = 1 : length(groups(k).members)
        i = groups(k).members(m);
        columns = (m - 1) * (numCoordinates + 1) + (1 : numCoordinates + 1);
        lengths(:, i) = output(:, columns(1));
        derivatives = output(:, columns(2 : end));
        momentArms{i} = -derivatives;
        velocities(:, i) = sum(jointVelocities{i} .* derivatives, 2);
    end
end
end
