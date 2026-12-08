% This function is part of the NMSM Pipeline, see file for full license.
%
% Parses XML settings for Ground contact personalization to determine
% intial inputs and parameters for optimization.
%
% (struct) -> (struct, struct, string)
% Returns the input values for Ground Contact Personalization.

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2022 Rice University and the Authors                      %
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

function [inputs, params, resultsDirectory] = ...
    parseGroundContactPersonalizationSettingsTree(settingsTree)
inputs = getInputs(settingsTree);
params = getParams(settingsTree);
resultsDirectory = getFieldByName(settingsTree, 'results_directory').Text;
if(isempty(resultsDirectory))
    resultsDirectory = pwd;
end
end

function inputs = getInputs(tree)
import org.opensim.modeling.*
inputDirectory = getTextFromField(getFieldByNameOrAlternate(tree, ...
    'input_directory', pwd));
inputs.inputOsimxFile = getTextFromField(getFieldByNameOrAlternate( ...
    tree, 'input_osimx_file', ''));
inputs.bodyModel = getFieldByNameOrError(tree, 'input_model_file').Text;
motionFile = getFieldByNameOrError(tree, 'input_motion_file').Text;
grfFile = getFieldByNameOrError(tree, 'input_grf_file').Text;
inputs.kinematicsFilterCutoff = str2double(getTextFromField( ...
    getFieldByNameOrAlternate(tree, 'kinematics_filter_cutoff', '6')));
inputs.latchingVelocity = str2double(getTextFromField( ...
    getFieldByNameOrAlternate(tree, 'latching_velocity', '0.05')));
inputs.gridWidth = str2double(getTextFromField( ...
    getFieldByNameOrAlternate(tree, 'grid_width', '5')));
if isempty(inputs.gridWidth) || isnan(inputs.gridWidth)
    inputs.gridWidth = 5;
end
inputs.gridHeight = str2double(getTextFromField( ...
    getFieldByNameOrAlternate(tree, 'grid_height', '15')));
if isempty(inputs.gridHeight) || isnan(inputs.gridHeight)
    inputs.gridHeight = 15;
end
if(~isempty(inputDirectory))
    try
        bodyModel = Model(inputs.bodyModel);
        inputs.motionFileName = fullfile(inputDirectory, motionFile);
        inputs.grfFileName = fullfile(inputDirectory, grfFile);
    catch
        bodyModel = Model(pwd, inputs.bodyModel);
        inputs.motionFileName = fullfile(pwd, inputDirectory, motionFile);
        inputs.grfFileName = fullfile(pwd, inputDirectory, grfFile);
        inputDirectory = fullfile(pwd, inputDirectory);
    end
else
    bodyModel = Model(fullfile(pwd, inputs.bodyModel));
    inputs.motionFileName = fullfile(pwd, motionFile);
    inputs.grfFileName = fullfile(pwd, grfFile);
    inputDirectory = pwd;
end

% Get inputs for each foot
inputs.surfaces = getContactSurfaces(inputs, tree);
inputs = getInitialValues(inputs, tree);
inputs = getOsimxInitialGuess(inputs, tree);
end

% (struct, struct) -> (struct)
% Gets inputs specific to each foot, such as experimental kinematics and
% ground reactions and foot marker names.
function output = getContactSurfaces(inputs, tree)
contactSurfaces = getFieldByNameOrError(tree, 'GCPContactSurfaceSet') ...
    .GCPContactSurface;
if length(contactSurfaces) == 1
    contactSurfaces = {contactSurfaces};
end
counter = 1;
for i=1:length(contactSurfaces)
    surface = contactSurfaces{i};
    if(strcmpi(surface.is_enabled.Text, 'true'))
        output{counter} = getFootData(surface);
        output{counter} = getGroundReactions(inputs.bodyModel, ...
            inputs.grfFileName, output{counter});
        output{counter} = getMotionTime(inputs.bodyModel, ...
            inputs.motionFileName, output{counter});
        verifyTime(output{counter}.grfTime, output{counter}.time);
        tempFields = {'grfTime', 'startTime', 'endTime'};
        output{counter} = rmfield(output{counter}, tempFields);
        counter = counter + 1;
    end
end
end

% (Model, string, struct) -> (struct)
% Determines the first and last included time point based on the input
% kinematics motion file and start and end times given for the foot.
function task = getMotionTime(bodyModel, motionFile, task)
import org.opensim.modeling.Storage
[~, ikTime, ~] = parseMotToComponents(...
    Model(bodyModel), Storage(motionFile));
startIndex = find(ikTime >= task.startTime, 1, 'first');
endIndex = find(ikTime <= task.endTime, 1, 'last');
task.time = ikTime(startIndex:endIndex);
end

% (Model, string, struct) -> (struct)
% Parses ground reaction data from a file. This will throw an exception if
% any needed column is missing.
function task = getGroundReactions(bodyModel, grfFile, task)
import org.opensim.modeling.Storage
[grfColumnNames, grfTime, grfData] = parseMotToComponents(...
    Model(bodyModel), Storage(grfFile));
startIndex = find(grfTime >= task.startTime, 1, 'first');
endIndex = find(grfTime <= task.endTime, 1, 'last');
task.grfTime = grfTime(startIndex:endIndex);
grf = NaN(3, length(task.grfTime));
moments = NaN(3, length(task.grfTime));
ec = NaN(3, length(task.grfTime));
for i=1:size(grfColumnNames', 1)
    label = grfColumnNames(i);
    for j = 1:3
        if strcmpi(label, task.forceColumns(j, :))
            grf(j, :) = grfData(i, startIndex:endIndex);
        end
        if strcmpi(label, task.momentColumns(j, :))
            moments(j, :) = grfData(i, startIndex:endIndex);
        end
        if strcmpi(label, task.electricalCenterColumns(j, :))
            ec(j, :) = grfData(i, startIndex:endIndex);
        end
    end
end
if any([isnan(grf) isnan(moments) isnan(ec)])
    throw(MException('', ['Unable to parse GRF file, check that ' ...
        'all necessary column labels are present']))
end
task.experimentalGroundReactionForces = grf;
task.experimentalGroundReactionMoments = moments;
task.electricalCenter = ec;
end

% (struct, struct, struct) -> (struct)
% Gets foot-specific options directly included in XML file, including
% names of markers and ground reaction columns.
function task = getFootData(tree)
task.isLeftFoot = strcmpi('true', ...
    getFieldByNameOrError(tree, 'is_left_foot').Text);
hindfootBodyName = getFieldByName(tree, 'hindfoot_body');
if ~isstruct(hindfootBodyName)
    throw(MException('', "<toes_coordinate> is replaced by <hindfoot_body> in the GCP settings file."))
else
    task.hindfootBodyName = hindfootBodyName.Text;
end
task.markerNames.toe = getFieldByNameOrError(tree, ...
    'toe_marker').Text;
task.markerNames.medial = getFieldByNameOrError(tree, ...
    'medial_marker').Text;
task.markerNames.lateral = getFieldByNameOrError(tree, ...
    'lateral_marker').Text;
task.markerNames.heel = getFieldByNameOrError(tree, ...
    'heel_marker').Text;
task.markerNames.midfootSuperior = getFieldByNameOrError(tree, ...
    'midfoot_superior_marker').Text;
task.startTime = str2double(getFieldByNameOrError(tree, ...
    'start_time').Text);
task.endTime = str2double(getFieldByNameOrError(tree, ...
    'end_time').Text);
task.beltSpeed = str2double(getFieldByNameOrError(tree, ...
    'belt_speed').Text);
task.forceColumns = cell2mat(split(getFieldByNameOrError(tree, ...
    'force_columns').Text));
task.momentColumns = cell2mat(split(getFieldByNameOrError(tree, ...
    'moment_columns').Text));
task.electricalCenterColumns = cell2mat(split( ...
    getFieldByNameOrError(tree, 'electrical_center_columns').Text));
end

% (Array of double, Array of double) -> (None)
% Confirms that the time points from ground reaction and kinematics data
% match in length and value.
function verifyTime(grfTime, ikTime)
if size(ikTime) ~= size(grfTime)
    throw(MException('', ['IK and GRF time columns have ' ...
        'different lengths']))
end
if any(abs(ikTime - grfTime) > 0.005)
    throw(MException('', 'IK and GRF time points are not equal'))
end
end

% Parses initial values.
function inputs = getInitialValues(inputs, tree)
inputs.initialRestingSpringLength = str2double(getTextFromField( ...
    getFieldByNameOrAlternate(tree, 'initial_resting_spring_length', ...
    '0.05')));
inputs.initialSpringConstants = str2double(getTextFromField( ...
    getFieldByNameOrAlternate(tree, 'initial_spring_constant', '2500')));
inputs.initialDampingFactor = str2double(getTextFromField( ...
    getFieldByNameOrAlternate(tree, 'initial_damping_factor', '1e-4')));
inputs.initialDynamicFrictionCoefficient = str2double(getTextFromField( ...
    getFieldByNameOrAlternate(tree, ...
    'initial_dynamic_friction_coefficient', '0')));
inputs.initialViscousFrictionCoefficient = str2double(getTextFromField( ...
    getFieldByNameOrAlternate(tree, ...
    'initial_viscous_friction_coefficient', '5')));
end

% (struct, struct) -> (struct)
% When <parse_initial_guess_from_osimx> is true, reads the contact surfaces
% of the input .osimx file to use as the initial guess in place of the
% initial_* values. GCP fits one set of contact parameters shared by every
% foot, so the osimx surfaces whose hindfoot body matches an enabled foot
% are averaged (they are identical in an .osimx file written by GCP). If
% no hindfoot body matches, every osimx surface is used. The values are
% applied in prepareGroundContactPersonalizationInputs, once the foot
% models and their spring markers exist.
function inputs = getOsimxInitialGuess(inputs, tree)
inputs.parseInitialGuessFromOsimx = strcmpi(getTextFromField( ...
    getFieldByNameOrAlternate(tree, 'parse_initial_guess_from_osimx', ...
    'false')), 'true');
if ~inputs.parseInitialGuessFromOsimx
    return
end
if isempty(inputs.inputOsimxFile)
    throw(MException('', ['<parse_initial_guess_from_osimx> is true ' ...
        'but no <input_osimx_file> is given.']))
end
osimx = parseOsimxFile(inputs.inputOsimxFile, Model(inputs.bodyModel));
if ~isfield(osimx, 'groundContact') || ...
        isempty(osimx.groundContact.contactSurface)
    throw(MException('', "The input .osimx file " + ...
        inputs.inputOsimxFile + " has no contact surfaces to use as " + ...
        "an initial guess."))
end
osimxSurfaces = osimx.groundContact.contactSurface;

footBodies = string(cellfun(@(surface) surface.hindfootBodyName, ...
    inputs.surfaces, 'UniformOutput', false));
osimxBodies = string(cellfun(@(surface) surface.hindfootBodyName, ...
    osimxSurfaces, 'UniformOutput', false));
used = ismember(osimxBodies, footBodies);
if ~any(used)
    warning("No contact surface in " + inputs.inputOsimxFile + ...
        " has the hindfoot body of an enabled foot (" + ...
        strjoin(footBodies, ", ") + "). The initial guess averages " + ...
        "every contact surface in the file (" + ...
        strjoin(osimxBodies, ", ") + ").")
    used(:) = true;
end
osimxSurfaces = osimxSurfaces(used);

numSprings = cellfun(@(surface) length(surface.springs), osimxSurfaces);
if any(numSprings ~= numSprings(1))
    throw(MException('', "The contact surfaces used for the initial " + ...
        "guess in " + inputs.inputOsimxFile + " have different " + ...
        "numbers of springs (" + strjoin(string(numSprings), ", ") + ")."))
end
springConstants = zeros(length(osimxSurfaces), numSprings(1));
scalars = zeros(length(osimxSurfaces), 5);
for i = 1 : length(osimxSurfaces)
    osimxSurfaces{i}.springs = orderSpringsByName( ...
        osimxSurfaces{i}.springs);
    springConstants(i, :) = cellfun(@(spring) spring.springConstant, ...
        osimxSurfaces{i}.springs);
    scalars(i, :) = [osimxSurfaces{i}.restingSpringLength, ...
        osimxSurfaces{i}.dampingFactor, ...
        osimxSurfaces{i}.dynamicFrictionCoefficient, ...
        osimxSurfaces{i}.viscousFrictionCoefficient, ...
        osimxSurfaces{i}.latchingVelocity];
end
if any(isnan(springConstants), 'all') || any(isnan(scalars), 'all')
    throw(MException('', "The contact surfaces in " + ...
        inputs.inputOsimxFile + " have missing or non-numeric values."))
end
if any(max(springConstants, [], 1) ~= min(springConstants, [], 1)) ...
        || any(max(scalars, [], 1) ~= min(scalars, [], 1))
    disp("The contact surfaces in " + inputs.inputOsimxFile + ...
        " have different parameters. The initial guess is their average.")
end

guess.springConstants = mean(springConstants, 1);
guess.restingSpringLength = mean(scalars(:, 1));
guess.dampingFactor = mean(scalars(:, 2));
guess.dynamicFrictionCoefficient = mean(scalars(:, 3));
guess.viscousFrictionCoefficient = mean(scalars(:, 4));
guess.surfaces = osimxSurfaces;
inputs.osimxInitialGuess = guess;

% Latching velocity is not a design variable, so the settings value is
% kept; a mismatch is reported because the osimx parameters were fit with
% the other value.
osimxLatchingVelocity = mean(scalars(:, 5));
if abs(osimxLatchingVelocity - inputs.latchingVelocity) > ...
        1e-12 * max(1, abs(inputs.latchingVelocity))
    disp("The latching velocity in " + inputs.inputOsimxFile + " (" + ...
        osimxLatchingVelocity + ") differs from <latching_velocity> (" ...
        + inputs.latchingVelocity + "). GCP uses " + ...
        inputs.latchingVelocity + ".")
end
end

% (Cell array of struct) -> (Cell array of struct)
% Orders osimx springs as spring_marker_1, spring_marker_2, ... so each
% spring constant lines up with the spring marker of the same number in
% the foot models. Springs with other names keep their file order.
function springs = orderSpringsByName(springs)
names = string(cellfun(@(spring) spring.name, springs, ...
    'UniformOutput', false));
numbers = str2double(extractAfter(names, "spring_marker_"));
if ~any(isnan(numbers))
    [~, order] = sort(numbers);
    springs = springs(order);
end
end

% Gets single-value params.
function params = getParams(tree)
params = struct();
params.restingSpringLengthInitialization = strcmpi(getTextFromField( ...
    getFieldByNameOrAlternate(tree, 'initialize_resting_spring_length', ...
    'true')), 'true');
params.diffMinChange = str2double(getTextFromField(...
    getFieldByNameOrAlternate(tree, 'diff_min_change', '1e-6')));
params.stepTolerance = str2double(getTextFromField(...
    getFieldByNameOrAlternate(tree, 'step_tolerance', '1e-6')));
params.optimalityTolerance = str2double(getTextFromField(...
    getFieldByNameOrAlternate(tree, 'optimality_tolerance', '1e-6')));
params.functionTolerance = str2double(getTextFromField(...
    getFieldByNameOrAlternate(tree, 'function_tolerance', '1e-6')));
params.maxIterations = str2double(getTextFromField(...
    getFieldByNameOrAlternate(tree, 'max_iterations', '400')));
params.maxFunctionEvaluations = str2double(getTextFromField(...
    getFieldByNameOrAlternate(tree, 'max_function_evaluations', ...
    '300000')));
params.tasks = getOptimizationTasks(tree);
end

% Gets cost terms and design variables included in each task.
function output = getOptimizationTasks(tree)
output = {};
tasks = getFieldByNameOrError(tree, 'GCPTaskList');
counter = 1;
gcpTasks = orderByIndex(tasks.GCPTask);
for i=1:length(gcpTasks)
    if(length(gcpTasks) == 1)
        task = gcpTasks;
    else
        task = gcpTasks{i};
    end
    if(strcmpi(task.is_enabled.Text, 'true'))
        output{counter} = getTaskDesignVariables(task);
        output{counter}.costTerms = parseRcnlCostTermSet( ...
            task.RCNLCostTermSet.RCNLCostTerm);
        output{counter}.neighborStandardDeviation = ...
            str2double(getTextFromField(getFieldByNameOrAlternate(task, ...
            'neighborStandardDeviation', '0.05')));
        counter = counter + 1;
    end
end
end

% (struct) -> (struct)
function output = getTaskDesignVariables(tree)
variables = ["springConstants", "dampingFactor", ...
    "dynamicFrictionCoefficient", "viscousFrictionCoefficient", ...
    "restingSpringLength", "kinematicsBSplineCoefficients", ...
    "electricalCenterX", "electricalCenterY", "electricalCenterZ", ...
    "forcePlateRotation"];
for i=1:length(variables)
    output.designVariables(i) = getBooleanLogicFromField( ...
        valueOrAlternate(tree, variables(i), 0));
end
end
