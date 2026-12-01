% This function is part of the NMSM Pipeline, see file for full license.
%
% (Array of number, struct) -> (Array of number)
% returns the cost for all rounds of the MuscleTendonLengthInitialization optimization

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

function cost = calcPassiveMomentTrackingCost(modeledValues, ...
    experimentalData, costTerm)

% MTLI uses 101 points per trial, and the masks below assume it
numPoints = [size(experimentalData.passiveData.inverseDynamicsMoments, 3) ...
    size(modeledValues.passiveModelMoments, 3)];
if any(numPoints ~= 101)
    throw(MException('', '%s', sprintf(['The passive_joint_moment ' ...
        'cost term needs passive trials with 101 time points, but the ' ...
        'passive inverse dynamics data has %d and the passive muscle ' ...
        'analysis data has %d. Resample the passive data to 101 ' ...
        'points.'], numPoints(1), numPoints(2))))
end
columnsWithAllZeros = ...
    all(experimentalData.passiveData.inverseDynamicsMoments == 0, 3);
inverseDynamicsMoments = ...
    experimentalData.passiveData.inverseDynamicsMoments( ...
    repmat(~columnsWithAllZeros, 1, 1, 101));
passiveModelMoments = modeledValues.passiveModelMoments( ...
    repmat(~columnsWithAllZeros, 1, 1, 101));
errorCenter = valueOrAlternate(costTerm, "errorCenter", 0);
maximumAllowableError = valueOrAlternate(costTerm, "maxAllowableError", 2);

cost = calcTrackingCostArray( ...
    passiveModelMoments, ...
    inverseDynamicsMoments, ...
    errorCenter, ...
    maximumAllowableError ...
    );
end