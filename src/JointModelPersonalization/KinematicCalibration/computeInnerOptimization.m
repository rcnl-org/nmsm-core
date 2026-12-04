% This function is part of the NMSM Pipeline, see file for full license.
%
% This function computes the inner optimization as defined in the Joint
% Model Personalization module by preparing and running the IK algorithm
% and returning a model with the new values
%
% When the compiled MEX version is available for the loaded OpenSim version
% and params.modelAdjustments describes the functions (see
% JointModelPersonalization.m), the whole evaluation runs in
% jmpInnerOptimizationMexWindows<version> instead of through the Java API.
%
% (Model, struct) -> (Model)
% Returns new model with inverse kinematic optimized marker positions

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Claire V. Hammond                                            %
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

function error = computeInnerOptimization(values, functions, modelFile, ...
    markerFileName, params)
persistent model mexName errorSize;
if isempty(mexName)
    mexName = getModelPersonalizationMex("jmp");
end
if mexName ~= "" && canUseMex(values, modelFile, params)
    try
        error = feval(mexName, char(modelFile), char(markerFileName), ...
            cellfun(@char, cellstr(params.markerNames), ...
            'UniformOutput', false), ...
            params.modelAdjustments.types, ...
            params.modelAdjustments.names, ...
            params.modelAdjustments.coordinates, ...
            round(reshape(values, 1, []), 10), ...
            params.modelAdjustments.anatomicalMarkers, ...
            getNumericParam(params, 'accuracy'), ...
            [getNumericParam(params, 'startTime'), ...
            getNumericParam(params, 'numFrames'), ...
            getNumericParam(params, 'frequency'), ...
            getNumericParam(params, 'finishTime')]);
        errorSize = size(error);
    catch exception
        % Same fallback as computeInverseKinematicsSquaredError
        if exception.identifier ~= "nmsm:jmpMex:trackingFailed" || ...
                isempty(errorSize)
            rethrow(exception)
        end
        error = 1e2 * ones(errorSize);
    end
    error = error / valueOrAlternate(params, "desiredError", 0.01);
    return
end
if isempty(model)
    model = Model(modelFile);
end
modelCopy = Model(model);
for i = 1:length(values)
    functions{i}(round(values(i), 10), modelCopy);
end
markersReference = makeJmpMarkerRef(modelCopy, markerFileName, params);
error = computeInnerOptimizationHeuristic(modelCopy, markersReference, ...
   params);
markersReference = libpointer;
java.lang.System.gc();
end

% The MEX file needs the model as a file and a description of every
% adjustment function. Other calls (e.g. calculateJointError with no
% functions and a Model) use the Java implementation.
function output = canUseMex(values, modelFile, params)
output = (ischar(modelFile) || isstring(modelFile)) && ...
    isfield(params, 'markerNames') && ...
    isfield(params, 'modelAdjustments') && ...
    numel(params.modelAdjustments.types) == numel(values);
end

function value = getNumericParam(params, name)
value = NaN;
if isfield(params, name) && isnumeric(params.(name)) && ...
        isscalar(params.(name))
    value = double(params.(name));
end
end
