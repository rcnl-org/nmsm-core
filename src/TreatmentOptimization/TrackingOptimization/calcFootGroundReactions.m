% This function is part of the NMSM Pipeline, see file for full license.
%
% This function loads the appropriate spring position and velocity
% directions to calculate the corresponding ground reaction forces and
% moments. The ground reaction forces and moments are calculated for both
% the parent (ex. calcaneus) and child body (ex. toes).
%
% (struct, struct, struct, struct) -> (struct)
% Returns ground reaction forces and moments at the parent and child body 

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Marleny Vega                                                 %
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

function groundReactions = calcFootGroundReactions(springPositions, ...
    springVelocities, params, bodyLocations)
    
for i = 1:length(params.contactSurfaces)
    if isfield(springPositions, 'shadowParent')
        % Shadow feet: spring forces come from the shadow foot springs and
        % are applied spring by spring at the same springs on the model's
        % foot, so the moments use the model's spring locations.
        [groundReactions.parentForces{i}, groundReactions.parentMoments{i}] = ...
            calcGroundReactionForcesAndMoments(springPositions.shadowParent{i}, ...
            springVelocities.shadowParent{i}, params.contactSurfaces{i}.parentSpringConstants, ...
            bodyLocations.midfootSuperior{i}, params.contactSurfaces{i}, ...
            springPositions.parent{i});
        [groundReactions.childForces{i}, groundReactions.childMoments{i}] = ...
            calcGroundReactionForcesAndMoments(springPositions.shadowChild{i}, ...
            springVelocities.shadowChild{i}, params.contactSurfaces{i}.childSpringConstants, ...
            bodyLocations.midfootSuperior{i}, params.contactSurfaces{i}, ...
            springPositions.child{i});
    else
        [groundReactions.parentForces{i}, groundReactions.parentMoments{i}] = ...
            calcGroundReactionForcesAndMoments(springPositions.parent{i}, ...
            springVelocities.parent{i}, params.contactSurfaces{i}.parentSpringConstants, ...
            bodyLocations.midfootSuperior{i}, params.contactSurfaces{i});
        [groundReactions.childForces{i}, groundReactions.childMoments{i}] = ...
            calcGroundReactionForcesAndMoments(springPositions.child{i}, ...
            springVelocities.child{i}, params.contactSurfaces{i}.childSpringConstants, ...
            bodyLocations.midfootSuperior{i}, params.contactSurfaces{i});
    end
end
end
% markerPositions and markerVelocities (frames x 3 x springs) are used for
% the spring forces. momentArmPositions, if given, are the spring locations
% used for the moments; otherwise markerPositions are used.
%
% This is the Ground Contact Personalization spring model
% (calcModeledVerticalGroundReactionForce,
% calcModeledHorizontalGroundReactionForces, and
% calcModeledGroundReactionMoments) evaluated for all frames and springs
% at once. Rows are frames and columns are springs.
function [forces, moments] = calcGroundReactionForcesAndMoments(markerPositions, ...
    markerVelocities, springConstants, midfootSuperiorPosition, contactSurface, ...
    momentArmPositions)
numSprings = size(springConstants, 2);
numFrames = size(markerPositions, 1);
if numSprings == 0
    forces = zeros(numFrames, 3);
    moments = zeros(numFrames, 3);
    return
end
markerPositions = reshape(markerPositions, numFrames, 3, numSprings);
markerVelocities = reshape(markerVelocities, numFrames, 3, numSprings);
if nargin < 6
    momentArmPositions = markerPositions;
else
    momentArmPositions = reshape(momentArmPositions, numFrames, 3, ...
        numSprings);
end
height = reshape(markerPositions(:, 2, :), numFrames, numSprings);
xVelocity = reshape(markerVelocities(:, 1, :), numFrames, numSprings);
yVelocity = reshape(markerVelocities(:, 2, :), numFrames, numSprings);
zVelocity = reshape(markerVelocities(:, 3, :), numFrames, numSprings);

% Vertical force (see calcModeledVerticalGroundReactionForce)
klow = 1e-1;
h = 1e-3;
c = 1e-3;
ymax = 1e-2;
v = (springConstants + klow) ./ (springConstants - klow);
s = (springConstants - klow) ./ 2;
constant = -s .* (v .* ymax - c .* log(cosh((ymax + h) ./ c)));
height = height - contactSurface.restingSpringLength;
height = 0.7 * tanh((1 / 0.7) * height);
verticalForce = -s .* (v .* height - c .* log(cosh((height + h) ./ c))) ...
    - constant;
verticalForce = verticalForce .* (1 - contactSurface.dampingFactor * ...
    yVelocity);

% Horizontal forces (see calcModeledHorizontalGroundReactionForces)
slipOffset = 1e-4;
xVelocity = xVelocity + contactSurface.beltSpeed;
slipVelocity = (xVelocity .^ 2 + zVelocity .^ 2) .^ 0.5;
slipVelocity(slipVelocity < 1e-10) = 0;
horizontalForce = verticalForce .* ( ...
    contactSurface.dynamicFrictionCoefficient * ...
    tanh(slipVelocity / contactSurface.latchingVelocity) + ...
    contactSurface.viscousFrictionCoefficient * slipVelocity);
xForce = -xVelocity ./ (slipVelocity + slipOffset) .* horizontalForce;
zForce = -zVelocity ./ (slipVelocity + slipOffset) .* horizontalForce;

% Moments about the midfoot superior point projected onto the floor (see
% calcModeledGroundReactionMoments): cross([dx, 0, dz], [Fx, Fy, Fz])
xOffset = reshape(momentArmPositions(:, 1, :), numFrames, numSprings) - ...
    midfootSuperiorPosition(:, 1);
zOffset = reshape(momentArmPositions(:, 3, :), numFrames, numSprings) - ...
    midfootSuperiorPosition(:, 3);
forces = [sum(xForce, 2), sum(verticalForce, 2), sum(zForce, 2)];
moments = [sum(-zOffset .* verticalForce, 2), ...
    sum(zOffset .* xForce - xOffset .* zForce, 2), ...
    sum(xOffset .* verticalForce, 2)];
end