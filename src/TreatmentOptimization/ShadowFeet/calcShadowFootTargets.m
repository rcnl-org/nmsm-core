% This function is part of the NMSM Pipeline, see file for full license.
%
% This function calculates, for each contact surface, the shadow foot
% coordinate values and speeds that match the pose and motion of the
% model's foot. hindfootKinematics{i} is numFrames x 12 for the model's
% hindfoot of contact surface i:
%   [rotation1..3, translation1..3, rotation1..3 rates, translation1..3
%    rates]
% from the inverse dynamics MEX, or from calcHindfootKinematicsFromPoints
% where the MEX does not provide them. The toe angle and speed come from
% the model's toe coordinate. The columns of each target match
% contactSurfaces{i}.shadowCoordinateNames.
%
% (struct, struct, cell array) -> (cell array, cell array)
% Calculates the shadow foot targets for the shadow foot constraint terms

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

function [targets, velocityTargets] = calcShadowFootTargets(values, ...
    inputs, hindfootKinematics)
targets = cell(1, length(inputs.contactSurfaces));
velocityTargets = cell(1, length(inputs.contactSurfaces));
for i = 1 : length(inputs.contactSurfaces)
    toeColumn = inputs.contactSurfaces{i}.toesCoordinateIndex;
    targets{i} = [values.positions(:, toeColumn), ...
        hindfootKinematics{i}(:, 1 : 6)];
    velocityTargets{i} = [values.velocities(:, toeColumn), ...
        hindfootKinematics{i}(:, 7 : 12)];
end
end
