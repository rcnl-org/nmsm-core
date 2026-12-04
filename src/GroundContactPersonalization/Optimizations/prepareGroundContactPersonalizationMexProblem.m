% This function is part of the NMSM Pipeline, see file for full license.
%
% Collects everything calcGroundContactPersonalizationTaskCost needs for
% one task into a flat struct for the compiled task cost
% (gcpModeledValuesMexWindows<version>, see src/core/mex/GcpCost.h). The
% values that do not change during the task are computed here once, the
% same way the MATLAB cost computes them. Returns [] when there is no MEX
% file for the loaded OpenSim version, or when the task uses something
% the MEX file does not reproduce; the MATLAB cost is used then.
%
% (struct, struct, double) -> (struct)

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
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

function problem = prepareGroundContactPersonalizationMexProblem( ...
    inputs, params, task)
problem = [];
mexName = getModelPersonalizationMex("gcp");
if mexName == ""
    return
end
taskParams = params.tasks{task};
% Cost term types in the order of the MEX file's CostType
typeNames = ["marker_position" "marker_slope" "rotation" "translation" ...
    "kinematic_periodicity" "vertical_grf" "vertical_grf_slope" ...
    "horizontal_grf" "horizontal_grf_slope" "ground_reaction_moment" ...
    "ground_reaction_moment_slope" "spring_constant_mean" ...
    "neighbor_spring_constant" "electrical_center_regularization" ...
    "force_plate_rotation_regularization"];
types = zeros(1, 0);
maxErrors = zeros(1, 0);
axes = zeros(3, 0);
try
    for term = 1:length(taskParams.costTerms)
        costTerm = taskParams.costTerms{term};
        if ~costTerm.isEnabled
            continue
        end
        type = find(typeNames == convertCharsToStrings(costTerm.type));
        if length(type) ~= 1
            % The MATLAB cost reports the unknown type
            return
        end
        types(end + 1) = type;
        maxErrors(end + 1) = costTerm.maxAllowableError;
        % As calcElectricalCenterShiftError
        if isfield(costTerm, 'axes')
            axes(:, end + 1) = [contains(lower(costTerm.axes), 'x'); ...
                contains(lower(costTerm.axes), 'y'); ...
                contains(lower(costTerm.axes), 'z')];
        else
            axes(:, end + 1) = true(3, 1);
        end
    end
catch
    return
end
usesMoments = any(ismember(types, [10 11]));
% calcGCPModeledValues only finds the spring positions the neighbor term
% needs when a moment term is enabled, so the MATLAB cost stops with an
% error otherwise.
if any(types == 13) && ~usesMoments
    return
end

problem.mexName = char(mexName);
% A new id for every task, so the MEX file parses the problem again
problem.id = char(java.util.UUID.randomUUID().toString());
problem.designVariables = double(taskParams.designVariables);
problem.springConstants = inputs.springConstants;
problem.dampingFactor = inputs.dampingFactor;
problem.dynamicFrictionCoefficient = inputs.dynamicFrictionCoefficient;
problem.viscousFrictionCoefficient = inputs.viscousFrictionCoefficient;
problem.restingSpringLength = inputs.restingSpringLength;
problem.latchingVelocity = inputs.latchingVelocity;
problem.neighborStandardDeviation = taskParams.neighborStandardDeviation;
problem.costTypes = types;
problem.costMaxAllowableErrors = maxErrors;
problem.costAxes = axes;

surfaces = cell(1, length(inputs.surfaces));
for foot = 1:length(inputs.surfaces)
    surfaces{foot} = makeSurface(inputs.surfaces{foot}, usesMoments);
    if isempty(surfaces{foot})
        problem = [];
        return
    end
end
problem.surfaces = [surfaces{:}];
end

function output = makeSurface(surface, usesMoments)
output = [];
required = ["model" "coordinateLabels" "footMarkerLocations" ...
    "footMarkerBodies" "springMarkerLocations" "springMarkerBodies"];
if ~all(isfield(surface, required)) || length(surface.time) < 2
    return
end
markerFields = fieldnames(surface.markerNames);
midfootIndex = find(strcmp(markerFields, 'midfootSuperior'));
if isempty(midfootIndex)
    if usesMoments
        return
    end
    midfootIndex = 0;
end
numFrames = length(surface.time);

modelFile = dir(surface.model);
if length(modelFile) ~= 1
    return
end
output.modelFile = fullfile(modelFile.folder, modelFile.name);
output.coordinateLabels = surface.coordinateLabels;
% pointKinematics takes the locations transposed
output.footMarkerLocations = surface.footMarkerLocations';
output.footMarkerBodies = double(surface.footMarkerBodies);
output.springMarkerLocations = surface.springMarkerLocations';
output.springMarkerBodies = double(surface.springMarkerBodies);
output.midfootIndex = midfootIndex;
output.time = surface.time;
output.positionMatrix = surface.jointKinematicsBSplines.position;
output.velocityMatrix = surface.jointKinematicsBSplines.velocity;
output.bSplineCoefficients = surface.bSplineCoefficients;
% The MEX file computes the experimental B-spline nodes and, when the
% force plate rotation is used, the rotated forces once per task itself:
% MATLAB's matrix routines can round differently with a different number
% of computational threads, and parallel workers use one.
output.experimentalJointPositions = surface.experimentalJointPositions;
output.experimentalForces = surface.experimentalGroundReactionForces;
output.experimentalMoments = surface.experimentalGroundReactionMoments;
output.forcesSlope = fieldOrNaN(surface, ...
    "experimentalGroundReactionForcesSlope", numFrames);
output.momentsSlope = fieldOrNaN(surface, ...
    "experimentalGroundReactionMomentsSlope", numFrames);
output.markerPositions = zeros(3, numFrames, length(markerFields));
output.markerVelocities = zeros(3, numFrames, length(markerFields));
for i = 1:length(markerFields)
    output.markerPositions(:, :, i) = ...
        surface.experimentalMarkerPositions.(markerFields{i});
    output.markerVelocities(:, :, i) = ...
        surface.experimentalMarkerVelocities.(markerFields{i});
end
output.electricalCenterShift = [surface.electricalCenterShiftX; ...
    surface.electricalCenterShiftY; surface.electricalCenterShiftZ];
output.forcePlateRotation = surface.forcePlateRotation;
angle = surface.forcePlateRotation;
% As rotateGroundReactions
output.rotationMatrix = [cos(angle), 0, sin(angle); 0, 1, 0; ...
    -sin(angle), 0, cos(angle)];
output.beltSpeed = surface.beltSpeed;
% As calcBSplineDerivative(surface.time, ..., 2, 25)
[output.slopePositionMatrix, output.slopeVelocityMatrix] = ...
    BSplineMatrices(2, 25, numFrames, surface.time(2) - surface.time(1));
end

% The slope cost terms fail in MATLAB without these fields; NaN keeps the
% MEX file from hiding that.
function value = fieldOrNaN(surface, name, numFrames)
if isfield(surface, name)
    value = surface.(name);
else
    value = NaN(3, numFrames);
end
end
