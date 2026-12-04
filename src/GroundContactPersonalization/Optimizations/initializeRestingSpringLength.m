% This function is part of the NMSM Pipeline, see file for full license.
%
% This optimization determines the ideal resting spring length for the 
% initial spring constants and experimental kinematics to match the 
% experimental vertical ground reaction force. This will not match well on 
% its own, but it will improve the performance of the next Ground Contact 
% Personalization stages. 
%
% (struct, struct) -> (struct)
% Initializes the resting spring length for Ground Contact Personalization.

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


function inputs = initializeRestingSpringLength(inputs)
for surface = 1:length(inputs.surfaces)
    [modeledJointPositions, modeledJointVelocities] = ...
        calcGCPJointKinematics( ...
        inputs.surfaces{surface}.experimentalJointPositions, ...
        inputs.surfaces{surface}.jointKinematicsBSplines, ...
        inputs.surfaces{surface}.bSplineCoefficients);

    % As this optimization only calibrates the resting spring length,
    % marker positions cannot change. Rows are frames and columns are
    % springs.
    kinematics = calcGCPPointKinematics(inputs.surfaces{surface}, ...
        Model(inputs.surfaces{surface}.model), modeledJointPositions, ...
        modeledJointVelocities);
    numFrames = size(modeledJointPositions, 2);
    numSprings = size(kinematics.springPositions, 3);
    modeledValues{surface}.springHeights = reshape( ...
        kinematics.springPositions(:, 2, :), numFrames, numSprings);
    modeledValues{surface}.springVelocities = reshape( ...
        kinematics.springVelocities(:, 2, :), numFrames, numSprings);
end

inputs.restingSpringLength = lsqnonlin( ...
    @(restingSpringLength) calcRestingSpringLengthCost( ...
    restingSpringLength, inputs, modeledValues), ...
    inputs.initialRestingSpringLength, [], []);
end

% Cost only depends on vertical ground reaction force tracking. Every frame
% and spring is evaluated at once.
function cost = calcRestingSpringLengthCost(restingSpringLength, ...
    inputs, modeledValues)
cost = [];
for surface = 1:length(inputs.surfaces)
    verticalForce = ...
        inputs.surfaces{surface}.experimentalGroundReactionForces(2, :);
    % The freglyVerticalGrf model closely approximates a linear spring
    % during contact while allowing a small force with a small slope to
    % exist for spring markers out of contact. This can help the
    % optimization algorithm find a better search direction when springs
    % are incorrectly out of contact.
    height = modeledValues{surface}.springHeights;
    velocity = modeledValues{surface}.springVelocities;
    klow = 1e-1;
    h = 1e-3;
    c = 5e-4;
    ymax = 1e-2;
    Kval = reshape(inputs.springConstants, 1, []);
    height = height - restingSpringLength;
    v = (Kval + klow) ./ (Kval - klow);
    s = (Kval - klow) ./ 2;
    constant = -s .* (v .* ymax - c .* log(cosh((ymax + h) ./ c)));
    freglyVerticalGrf = -s .* (v .* height - c .* ...
        log(cosh((height + h) ./ c))) - constant;
    modeledVerticalGrf = sum(freglyVerticalGrf .* (1 + ...
        inputs.dampingFactor * velocity), 2)';
    cost = [cost sqrt(1 / length(verticalForce)) * ...
        (verticalForce - modeledVerticalGrf)];
end
end
