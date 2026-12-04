% This function is part of the NMSM Pipeline, see file for full license.
%
% Collects the constant data of the NCP fmincon objective
% (computeNeuralControlCostFunction.m) and 'magnitude' normalization
% constraint for the compiled MEX implementation
% (src/core/mex/NcpModeledValues.cpp, see NcpCost.h). The data only holds
% what the enabled cost terms need, plus the muscle curve values, which
% only depend on the constant fiber lengths and velocities.
%
% Returns [] when no NCP MEX file is available (see
% getModelPersonalizationMex.m) or the problem is one the MEX file does
% not take, e.g. an unknown cost term type or activation_tracking without
% MTP activations. The caller then uses the MATLAB implementation, which
% also reports those problems.
%
% data.mexName is the MEX function to call:
%   cost = feval(data.mexName, data, values)
%   ceq = feval(data.mexName, data, values, normalizationTarget)
%
% (struct, struct, Array of double) -> (struct)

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

function data = prepareNcpMexData(inputs, params, initialValues)
data = [];
mexName = getModelPersonalizationMex("ncp");
if mexName == ""
    return
end
if ~workersCanRunMex()
    fprintf(['[NCP] Not using the NCP MEX file: the parallel pool uses ' ...
        'thread-based workers, which cannot run MEX functions. Start a ' ...
        'process-based pool, parpool(''Processes''), to use it.\n']);
    return
end
[costTerms, supported] = getCostTerms(inputs, params);
if ~supported
    return
end
numTrials = inputs.numTrials;
numMuscles = inputs.numMuscles;
numPoints = inputs.numPoints;
data.mexName = mexName;
% Each new problem gets a new key, so the MEX file (in every parallel
% worker) parses the data again instead of using an older problem
[~, data.key] = fileparts(tempname);
data.numTrials = numTrials;
data.numPoints = numPoints;
data.numNodes = inputs.numNodes;
data.numMuscles = numMuscles;
data.numSynergies = inputs.numSynergies;
data.groupNumSynergies = cellfun(@(group) group.numSynergies, ...
    inputs.synergyGroups);
data.groupNumMuscles = cellfun(@(group) length(group.muscleNames), ...
    inputs.synergyGroups);
data.fixedSynergyVectorFlat = [];
data.bilateralNumWeights = 0;
if ~inputs.optimize_synergy_vectors
    data.fixedSynergyVectorFlat = inputs.fixedSynergyVectorFlat;
elseif inputs.enforce_bilateral_symmetry
    data.bilateralNumWeights = inputs.numWeightsPerGroup(1);
end
data.Bmatrix = inputs.Bmatrix;
data.costTermTypes = costTerms(1, :);
data.costTermMaxAllowableErrors = costTerms(2, :);
data.costTermErrorCenters = costTerms(3, :);

data.numJoints = 0;
data.momentArms = [];
data.maxIsometricForce = [];
data.cosPennationAngle = [];
data.activeForce = [];
data.forceVelocity = [];
data.passiveForce = [];
data.inverseDynamicsMoments = [];
if any(data.costTermTypes == 1)
    % calcMuscleJointMoments.m
    data.numJoints = size(inputs.momentArms, 2);
    numJoints = data.numJoints;
    if ~isequal(size(inputs.momentArms, 1:4), ...
            [numTrials numJoints numMuscles numPoints]) || ...
            ~isequal(size(inputs.normalizedFiberLengths, 1:3), ...
            [numTrials numMuscles numPoints]) || ...
            ~isequal(size(inputs.normalizedFiberVelocities, 1:3), ...
            [numTrials numMuscles numPoints]) || ...
            ~isequal(size(inputs.inverseDynamicsMoments, 1:3), ...
            [numTrials numJoints numPoints]) || ...
            numel(inputs.maxIsometricForce) ~= numMuscles || ...
            numel(inputs.pennationAngle) ~= numMuscles
        data = [];
        return
    end
    data.momentArms = inputs.momentArms;
    data.maxIsometricForce = inputs.maxIsometricForce;
    data.cosPennationAngle = cos(inputs.pennationAngle);
    data.activeForce = activeForceLengthCurve( ...
        inputs.normalizedFiberLengths);
    data.forceVelocity = forceVelocityCurve( ...
        inputs.normalizedFiberVelocities);
    data.passiveForce = passiveForceLengthCurve( ...
        inputs.normalizedFiberLengths);
    data.inverseDynamicsMoments = inputs.inverseDynamicsMoments;
end

% makeMtpActivatonSubset.m
data.hasMtpColumns = isfield(inputs, 'mtpActivationsColumnNames');
data.mtpMask = false(1, 0);
if data.hasMtpColumns
    data.mtpMask = ismember(inputs.muscleTendonColumnNames, ...
        inputs.mtpActivationsColumnNames);
    if numel(data.mtpMask) ~= numMuscles
        data = [];
        return
    end
end
data.hasMtpActivations = isfield(inputs, 'mtpActivations');
data.mtpActivations = [];
if any(data.costTermTypes == 2)
    data.mtpActivations = inputs.mtpActivations;
    if ~isequal(size(data.mtpActivations, 1:3), ...
            [numTrials sum(data.mtpMask) numPoints])
        data = [];
        return
    end
end

data.activationGroups = {};
data.fiberLengthGroups = {};
if any(data.costTermTypes == 5)
    data.activationGroups = params.activationGroups;
end
if any(data.costTermTypes == 6)
    data.fiberLengthGroups = params.normalizedFiberLengthGroups;
end
if ~validGroups(data.activationGroups, numMuscles) || ...
        ~validGroups(data.fiberLengthGroups, numMuscles)
    data = [];
    return
end

% Anything else the MEX file does not take shows up as a setup error
try
    feval(mexName, data, initialValues);
catch exception
    fprintf("[NCP] Not using the NCP MEX file: %s\n", exception.message);
    data = [];
end
end

% Rows: type code, max allowable error, error center of each enabled term
function [costTerms, supported] = getCostTerms(inputs, params)
costTerms = zeros(3, 0);
supported = true;
for term = 1:length(params.costTerms)
    costTerm = params.costTerms{term};
    if ~costTerm.isEnabled
        continue
    end
    errorCenter = 0;
    switch costTerm.type
        case "moment_tracking"
            type = 1;
        case "activation_tracking"
            % calcNcpCost.m throws an error without MTP activations
            if ~isfield(inputs, 'mtpActivations') || ...
                    ~isfield(inputs, 'mtpActivationsColumnNames')
                supported = false;
                return
            end
            type = 2;
        case {"activation_minimization", "muscle_activation_minimization"}
            type = 3;
            errorCenter = valueOrAlternate(costTerm, "errorCenter", 0);
        case "synergy_activation_minimization"
            type = 4;
            errorCenter = valueOrAlternate(costTerm, "errorCenter", 0);
        case "grouped_activations"
            type = 5;
        case "grouped_fiber_lengths"
            type = 6;
        otherwise
            % calcNcpCost.m throws an error
            supported = false;
            return
    end
    if ~isnumeric(costTerm.maxAllowableError) || ...
            ~isscalar(costTerm.maxAllowableError) || ...
            ~isnumeric(errorCenter) || ~isscalar(errorCenter)
        supported = false;
        return
    end
    costTerms(:, end + 1) = [type; double(costTerm.maxAllowableError); ...
        double(errorCenter)]; %#ok<AGROW>
end
end

% fmincon evaluates the objective on the parallel pool (UseParallel), and
% thread-based workers cannot run MEX functions
function canRun = workersCanRunMex()
canRun = true;
try
    pool = gcp('nocreate');
catch
    return % no Parallel Computing Toolbox, fmincon runs in this process
end
if ~isempty(pool)
    canRun = ~isa(pool, 'parallel.ThreadPool');
    return
end
settings = parallel.Settings;
if ~settings.Pool.AutoCreate
    return
end
% fmincon will start a pool with the default profile; parcluster does not
% take thread-based profiles
try
    parcluster(parallel.defaultProfile());
catch
    canRun = false;
end
end

% Muscle groups must be index lists into the activations' muscles
function valid = validGroups(groups, numMuscles)
valid = iscell(groups) || isempty(groups);
for i = 1:numel(groups)
    group = groups{i};
    valid = valid && isnumeric(group) && isreal(group) && ...
        all(group >= 1 & group <= numMuscles & group == round(group));
end
end
