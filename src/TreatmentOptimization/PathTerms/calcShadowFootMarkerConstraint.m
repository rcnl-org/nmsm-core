% This function is part of the NMSM Pipeline, see file for full license.
%
% This function calculates the difference between a hindfoot marker on a
% shadow foot and the same marker on the model's foot, along one lab axis,
% for position (shadow_foot_marker_position) or velocity
% (shadow_foot_marker_velocity). The heel, midfoot superior, and lateral
% markers fix all six shadow hindfoot degrees of freedom; the shadow toe
% angle is coupled to the model's toe angle. The terms are split into one
% term per marker and axis in setupShadowFeet, so each term returns a
% single column.
%
% (struct, struct) -> (Array of number, struct)
% Calculates a shadow foot marker path constraint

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

function [pathTerm, constraintTerm] = calcShadowFootMarkerConstraint( ...
    constraintTerm, modeledValues)
surface = constraintTerm.shadowSurfaceIndex;
marker = constraintTerm.shadowMarkerIndex;
axis = constraintTerm.shadowAxis;
locations = modeledValues.bodyLocations;
if constraintTerm.shadowIsVelocity
    pathTerm = ...
        locations.shadowHindfootMarkerVelocities{surface}(:, axis, marker) - ...
        locations.hindfootMarkerVelocities{surface}(:, axis, marker);
else
    pathTerm = ...
        locations.shadowHindfootMarkers{surface}(:, axis, marker) - ...
        locations.hindfootMarkers{surface}(:, axis, marker);
end
end
