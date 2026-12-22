% This function is part of the NMSM Pipeline, see file for full license.
%
% Calculates the ground positions and velocities of a foot's markers and
% spring markers at every frame of the given joint kinematics.
%
% Foot markers and spring markers are calculated together. With the point
% kinematics MEX function (Windows), this is one call for all frames and
% points. Otherwise, each frame sets the model state once, reads each
% body's transform and spatial velocity once, and calculates every point
% on that body from them, instead of asking OpenSim for each marker.
%
% kinematics.markerPositions and kinematics.markerVelocities hold a 3 x
% frames array for each foot marker named in surface.markerNames.
% kinematics.springPositions and kinematics.springVelocities are frames x
% 3 x springs.
%
% (struct, Model, 2D Array of double, 2D Array of double) -> (struct)
% Returns foot marker and spring marker positions and velocities.

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2026 Rice University and the Authors                      %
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

function kinematics = calcGCPPointKinematics(surface, model, ...
    jointPositions, jointVelocities)
if strlength(surface.pointKinematicsMex) > 0
    [positions, velocities] = calcPointKinematicsMex(surface, ...
        jointPositions, jointVelocities);
else
    [positions, velocities] = calcPointKinematicsByBody(surface, model, ...
        jointPositions, jointVelocities);
end
markerNamesFields = fieldnames(surface.markerNames);
for i = 1:length(markerNamesFields)
    kinematics.markerPositions.(markerNamesFields{i}) = ...
        squeeze(positions(:, :, i))';
    kinematics.markerVelocities.(markerNamesFields{i}) = ...
        squeeze(velocities(:, :, i))';
end
springs = length(markerNamesFields) + 1 : size(positions, 3);
kinematics.springPositions = positions(:, :, springs);
kinematics.springVelocities = velocities(:, :, springs);
end

% Each foot has its own copy of the MEX function, which keeps its foot
% model loaded between calls. The model is loaded on the first call.
function [positions, velocities] = calcPointKinematicsMex(surface, ...
    jointPositions, jointVelocities)
mexFunction = surface.pointKinematicsMex;
try
    [positions, velocities] = feval(mexFunction, surface.time', ...
        jointPositions', jointVelocities', ...
        surface.pointKinematicsLocations, ...
        surface.pointKinematicsBodies, surface.coordinateLabels);
catch
    evalc("feval(mexFunction, char(surface.model))");
    [positions, velocities] = feval(mexFunction, surface.time', ...
        jointPositions', jointVelocities', ...
        surface.pointKinematicsLocations, ...
        surface.pointKinematicsBodies, surface.coordinateLabels);
end
end

% Points are columns of surface.pointKinematicsLocations, on the bodies
% with BodySet indices surface.pointKinematicsBodies. Joint positions and
% velocities have a row for each coordinate in the model's CoordinateSet.
function [positions, velocities] = calcPointKinematicsByBody(surface, ...
    model, jointPositions, jointVelocities)
state = model.initSystem();
coordinateSet = model.getCoordinateSet();
bodySet = model.getBodySet();
numFrames = size(jointPositions, 2);
locations = surface.pointKinematicsLocations;
numPoints = size(locations, 2);
bodyIndices = unique(surface.pointKinematicsBodies);
pointsOnBody = cell(1, length(bodyIndices));
for b = 1:length(bodyIndices)
    pointsOnBody{b} = find(surface.pointKinematicsBodies == ...
        bodyIndices(b));
end
positions = zeros(numFrames, 3, numPoints);
velocities = zeros(numFrames, 3, numPoints);
rotation = zeros(3);
for i = 1:numFrames
    for j = 1:size(jointPositions, 1)
        coordinateSet.get(j - 1).setValue(state, jointPositions(j, i));
        coordinateSet.get(j - 1).setSpeedValue(state, ...
            jointVelocities(j, i));
    end
    model.assemble(state);
    model.realizeVelocity(state);
    for b = 1:length(bodyIndices)
        body = bodySet.get(bodyIndices(b));
        transform = body.getTransformInGround(state);
        bodyRotation = transform.R();
        for row = 1:3
            for column = 1:3
                rotation(row, column) = bodyRotation.get(row - 1, ...
                    column - 1);
            end
        end
        origin = Vec3ToArray(transform.p())';
        spatialVelocity = body.getVelocityInGround(state);
        angularVelocity = Vec3ToArray(spatialVelocity.get(0))';
        originVelocity = Vec3ToArray(spatialVelocity.get(1))';
        % Point position is origin + R * location, and point velocity is
        % origin velocity + angular velocity x (R * location).
        offsets = rotation * locations(:, pointsOnBody{b});
        positions(i, :, pointsOnBody{b}) = origin + offsets;
        velocities(i, :, pointsOnBody{b}) = originVelocity + ...
            cross(repmat(angularVelocity, 1, size(offsets, 2)), offsets);
    end
end
end
