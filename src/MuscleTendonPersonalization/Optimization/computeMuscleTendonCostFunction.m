% This function is part of the NMSM Pipeline, see file for full license.
%
% (Array of number, struct) -> (Array of number)
% returns the cost for all rounds of the Muscle Tendon optimization
%
% When the compiled MEX file mtpModeledValuesMexWindows is available (see
% getModelPersonalizationMex), the whole evaluation runs in it. Problems it
% does not implement exactly (it raises nmsm:mtpMex:unsupported) use the
% MATLAB implementation below.

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Marleny Vega, Claire V. Hammond                              %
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

function cost = computeMuscleTendonCostFunction(secondaryValues, ...
    primaryValues, isIncluded, inputs, params)
persistent mexName
if isempty(mexName)
    mexName = getModelPersonalizationMex("mtp");
end
if mexName ~= ""
    try
        cost = feval(mexName, 'cost', secondaryValues, ...
            primaryValues, isIncluded, inputs, params);
        return
    catch exception
        if exception.identifier ~= "nmsm:mtpMex:unsupported"
            rethrow(exception)
        end
    end
end
values = makeMtpValuesAsStruct(secondaryValues, primaryValues, ...
    isIncluded, inputs);
modeledValues = calcMtpModeledValues(values, inputs, params);
if isfield(inputs, "synergyExtrapolation")
    synxModeledValues = calcMtpSynXModeledValues(values, inputs, params);
    cost = calcMtpCost(values, synxModeledValues, modeledValues, ...
        inputs, params);
else
    cost = calcMtpCost(values, struct(), modeledValues, ...
        inputs, params);
end
end