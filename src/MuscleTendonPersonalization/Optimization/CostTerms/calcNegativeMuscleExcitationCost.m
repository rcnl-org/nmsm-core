% This function is part of the NMSM Pipeline, see file for full license.
%
% Penalizes negative muscle excitations. Only the part of each excitation
% below zero counts, so nonnegative excitations add no cost:
%
%   sum(((min(e, 0) - errorCenter) / maxAllowableError) .^ 2) / numel(e)
%
% with errorCenter fixed at 0. With synergy extrapolation the SynX
% excitations (scaled EMG plus residuals, and extrapolated excitations)
% are used, otherwise the scaled EMG excitations.
%
% (struct, struct, struct) -> (number)

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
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

function cost = calcNegativeMuscleExcitationCost(modeledValues, costTerm)
maximumAllowableError = valueOrAlternate(costTerm, "maxAllowableError", ...
    0.01);
cost = calcDeviationCostTerm(min(modeledValues.muscleExcitations, 0), ...
    0, maximumAllowableError);
end
