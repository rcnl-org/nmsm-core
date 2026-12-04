% This function is part of the NMSM Pipeline, see file for full license.
%
% This function calculates the modeled values for every frame of
% modeledJointPositions based on the true values in the isCalculated
% boolean array, determined using included costs in the current stage.
%
% isCalculated indices (in order);
%   - Marker positions and velocities
%   - Vertical ground reaction force
%   - Horizontal ground reaction force
%   - Ground reaction moments
%
% Saving and plotting pass calculateAllValues = true to calculate every
% value regardless of the task's cost terms.
%
% Foot marker and spring marker kinematics come from one call for all
% frames (calcGCPPointKinematics), and the spring model is evaluated for
% all frames and springs at once. The spring model formulas and the order
% of their operations and sums are those of
% calcModeledVerticalGroundReactionForce,
% calcModeledHorizontalGroundReactionForces, and
% calcModeledGroundReactionMoments, which evaluate one frame at a time.
%
% (struct, struct, Array of double, Array of double, struct, struct,
% double, struct, logical) -> (struct)
% Calculate modeled values for the GCP cost function.

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Claire V. Hammond, Spencer Williams                          %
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

function modeledValues = calcGCPModeledValues(inputs, values, ...
    modeledJointPositions, modeledJointVelocities, params, task, foot, ...
    models, calculateAllValues)
surface = inputs.surfaces{foot};
% If a design variable is not included, its static value from the inputs
% struct is temporarily placed in values so it can be used to calculate
% modeled values.
if ~params.tasks{task}.designVariables(1)
    values.springConstants = inputs.springConstants;
end
if ~params.tasks{task}.designVariables(2)
    values.dampingFactor = inputs.dampingFactor;
end
if ~params.tasks{task}.designVariables(3)
    values.dynamicFrictionCoefficient = inputs.dynamicFrictionCoefficient;
end
if ~params.tasks{task}.designVariables(4)
    values.viscousFrictionCoefficient = inputs.viscousFrictionCoefficient;
end
if ~params.tasks{task}.designVariables(5)
    values.restingSpringLength = inputs.restingSpringLength;
end

% Determine which modeled values to calculate based on included cost terms.
includedCostTypes = strings(1, 0);
for term = 1:length(params.tasks{task}.costTerms)
    if params.tasks{task}.costTerms{term}.isEnabled
        includedCostTypes(end + 1) = convertCharsToStrings( ...
            params.tasks{task}.costTerms{term}.type); %#ok<AGROW>
    end
end
isCalculated = ones(4, 1);
if ~any(includedCostTypes == "ground_reaction_moment" | ...
        includedCostTypes == "ground_reaction_moment_slope")
    isCalculated(4) = false;
    if ~any(includedCostTypes == "horizontal_grf" | ...
            includedCostTypes == "horizontal_grf_slope")
        isCalculated(3) = false;
    end
end
if nargin > 8 && calculateAllValues
    isCalculated = ones(4, 1);
end
calculateNeighborWeights = any(includedCostTypes == ...
    "neighbor_spring_constant");

% Foot marker and spring marker positions and velocities
kinematics = calcGCPPointKinematics(surface, models.("model_" + foot), ...
    modeledJointPositions, modeledJointVelocities);
modeledValues.markerPositions = kinematics.markerPositions;
modeledValues.markerVelocities = kinematics.markerVelocities;
numFrames = size(modeledJointPositions, 2);
numSprings = size(kinematics.springPositions, 3);
springXPosition = reshape(kinematics.springPositions(:, 1, :), ...
    numFrames, numSprings);
springHeight = reshape(kinematics.springPositions(:, 2, :), ...
    numFrames, numSprings);
springZPosition = reshape(kinematics.springPositions(:, 3, :), ...
    numFrames, numSprings);

% Vertical ground reaction force. Rows of spring forces are frames and
% columns are springs.
verticalSpringForces = calcVerticalSpringForces(values.springConstants, ...
    values.dampingFactor, values.restingSpringLength, springHeight, ...
    reshape(kinematics.springVelocities(:, 2, :), numFrames, numSprings));
modeledValues.verticalGrf = sum(verticalSpringForces, 2)';

% Horizontal ground reaction force
if isCalculated(3) || isCalculated(4)
    [anteriorSpringForces, lateralSpringForces] = ...
        calcHorizontalSpringForces(values, surface.beltSpeed, ...
        inputs.latchingVelocity, verticalSpringForces, ...
        reshape(kinematics.springVelocities(:, 1, :), numFrames, ...
        numSprings), ...
        reshape(kinematics.springVelocities(:, 3, :), numFrames, ...
        numSprings));
    modeledValues.anteriorGrf = sum(anteriorSpringForces, 2)';
    modeledValues.lateralGrf = sum(lateralSpringForces, 2)';
end

% Ground reaction moments about the modeled midfoot superior marker
% projected onto the floor. For calculating moments, we assume rigid
% bodies do not intersect. Each spring's moment is
% cross([xOffset, 0, zOffset], [Fx, Fy, Fz]).
if isCalculated(4)
    midfootSuperiorPosition = modeledValues.markerPositions.midfootSuperior;
    xOffset = springXPosition - midfootSuperiorPosition(1, :)';
    zOffset = springZPosition - midfootSuperiorPosition(3, :)';
    modeledValues.xGrfMoment = sum(-zOffset .* verticalSpringForces, 2)';
    modeledValues.yGrfMoment = sum(zOffset .* anteriorSpringForces - ...
        xOffset .* lateralSpringForces, 2)';
    modeledValues.zGrfMoment = sum(xOffset .* verticalSpringForces, 2)';
end

% Calculate marker- and time-specific Gaussian weights for stiffness
% deviation from neighbors cost.
if calculateNeighborWeights
    modeledValues.gaussianWeights = calcGaussianWeights( ...
        springXPosition, springHeight, springZPosition, ...
        params.tasks{task}.neighborStandardDeviation);
end
end

% The freglyVerticalGrf model closely approximates a linear spring during
% contact while allowing a small force with a small slope to exist for
% spring markers out of contact. See
% calcModeledVerticalGroundReactionForce for the model and its smooth
% height limit.
function springForces = calcVerticalSpringForces(springConstants, ...
    dampingFactor, springRestingLength, height, verticalVelocity)
% Small out-of-contact stiffness to improve gradient
klow = 1e-1;
% Horizontal offset of slope transition region
h = 1e-3;
% Curvature of transition between linear regions
c = 1e-3;
% Height where out-of-contact force becomes zero
ymax = 1e-2;
springConstants = reshape(springConstants, 1, []);
v = (springConstants + klow) ./ (springConstants - klow);
s = (springConstants - klow) ./ 2;
constant = -s .* (v .* ymax - c .* log(cosh((ymax + h) ./ c)));
height = height - springRestingLength;
height = 0.7*tanh((1/0.7)*height);
freglyVerticalGrf = -s .* (v .* height - c .* ...
    log(cosh((height + h) ./ c))) - constant;
springForces = freglyVerticalGrf .* (1 - dampingFactor * ...
    verticalVelocity);
end

% Friction forces oppose the spring marker velocity relative to the belt.
% See calcModeledHorizontalGroundReactionForces.
function [anteriorForces, lateralForces] = calcHorizontalSpringForces( ...
    values, beltSpeed, latchVelocity, verticalForces, xVelocity, ...
    zVelocity)
slipOffset = 1e-4;
% Add belt speed to account for treadmill motion (0 for stationary force
% plates).
xVelocity = xVelocity + beltSpeed;
slipVelocity = (xVelocity .^ 2 + zVelocity .^ 2) .^ 0.5;
slipVelocity(slipVelocity < 1e-10) = 0;
horizontalGrfMagnitude = verticalForces .* ( ...
    values.dynamicFrictionCoefficient * ...
    tanh(slipVelocity / latchVelocity) + ...
    values.viscousFrictionCoefficient * slipVelocity);
% Slip offset prevents division by zero at any time point.
anteriorForces = -xVelocity ./ (slipVelocity + slipOffset) .* ...
    horizontalGrfMagnitude;
lateralForces = -zVelocity ./ (slipVelocity + slipOffset) .* ...
    horizontalGrfMagnitude;
end

% Calculates a 3D Gaussian weight between each pair of springs at each
% frame. Weights are frames x springs x springs, symmetric in the last two
% dimensions, and zero between a spring and itself.
function weights = calcGaussianWeights(xPosition, height, zPosition, ...
    standardDeviation)
[numFrames, numSprings] = size(xPosition);
[first, second] = find(triu(true(numSprings), 1));
first = first';
second = second';
pairWeights = exp(-1 / (2 * standardDeviation ^ 2) * ...
    ((xPosition(:, first) - xPosition(:, second)) .^ 2 + ...
    (height(:, first) - height(:, second)) .^ 2 + ...
    (zPosition(:, first) - zPosition(:, second)) .^ 2));
frames = (1:numFrames)';
weights = zeros(numFrames, numSprings, numSprings);
weights(frames + numFrames * (first - 1) + ...
    numFrames * numSprings * (second - 1)) = pairWeights;
weights(frames + numFrames * (second - 1) + ...
    numFrames * numSprings * (first - 1)) = pairWeights;
end
