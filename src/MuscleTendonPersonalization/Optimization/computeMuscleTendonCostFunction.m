% This function is part of the NMSM Pipeline, see file for full license.
%
% (Array of number, struct) -> (Array of number)
% returns the cost for all rounds of the Muscle Tendon optimization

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
values = makeMtpValuesAsStruct(secondaryValues, primaryValues, ...
    isIncluded, inputs);
if isfield(inputs, "mtpFast")
    % Precomputed and cached evaluation, see prepareMtpFastEvaluation
    isSynx = isfield(inputs, "synergyExtrapolation");
    % With SynX, the moments without SynX are only used by this cost term
    needsMoments = ~isSynx || any(cellfun(@(term) term.isEnabled && ...
        term.type == "inverse_dynamics_load_tracking", params.costTerms));
    modeledValues = calcMtpModeledValuesFast(values, inputs, false, ...
        needsMoments);
    if isSynx
        synxModeledValues = calcMtpModeledValuesFast(values, inputs, true);
    else
        synxModeledValues = struct();
    end
    cost = calcMtpCost(values, synxModeledValues, modeledValues, ...
        inputs, params);
    return
end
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