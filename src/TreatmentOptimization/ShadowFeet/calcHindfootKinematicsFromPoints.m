% This function is part of the NMSM Pipeline, see file for full license.
%
% This function calculates the model's hindfoot kinematics for each
% contact surface from point kinematics of the hindfoot origin and of unit
% points along its x, y, and z axes. It is used where the inverse dynamics
% MEX does not return hindfoot kinematics (see hasTreatmentOptimizationMex)
% and gives the same numFrames x 12 array per surface:
%   [rotation1..3, translation1..3, rotation1..3 rates, translation1..3
%    rates]
%
% (struct, cell array, cell array) -> (cell array)
% Calculates hindfoot kinematics from hindfoot frame points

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

function hindfootKinematics = calcHindfootKinematicsFromPoints(inputs, ...
    hindfootFrames, hindfootFrameVelocities)
hindfootKinematics = cell(1, length(inputs.contactSurfaces));
for i = 1 : length(inputs.contactSurfaces)
    isLeftFoot = inputs.contactSurfaces{i}.isLeftFoot;
    % [frames, xyz, point] with points origin, +x, +y, +z
    points = reshape(hindfootFrames{i}, size(hindfootFrames{i}, 1), 3, 4);
    pointVelocities = reshape(hindfootFrameVelocities{i}, ...
        size(hindfootFrameVelocities{i}, 1), 3, 4);
    origin = points(:, :, 1);
    originVelocity = pointVelocities(:, :, 1);
    % R(row, column, frame): column c is body axis c expressed in ground
    R = permute(points(:, :, 2 : 4) - origin, [2 3 1]);
    RDot = permute(pointVelocities(:, :, 2 : 4) - originVelocity, ...
        [2 3 1]);
    hindfootKinematics{i} = [calcHindfootJointAngles(R, isLeftFoot), ...
        origin, calcHindfootJointAngleRates(R, RDot, isLeftFoot), ...
        originVelocity];
end
end
