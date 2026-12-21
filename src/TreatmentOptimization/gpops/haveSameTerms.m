% This function is part of the NMSM Pipeline, see file for full license.
%
% The GPOPS continuous and endpoint functions keep their cost and
% constraint terms between calls, because the terms cache indices that
% GPOPS would otherwise discard with its copy of auxdata. This checks that
% the kept terms belong to the same set of terms. The kept terms are also
% cleared whenever a run starts (initializeMexOrMatlabParallelFunctions),
% so this is a cheap safety check, not a full comparison.
%
% (cell array, cell array) -> (logical)
% Returns whether cached terms can stand in for the given terms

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

function same = haveSameTerms(cachedTerms, terms)
same = ~isempty(cachedTerms) && numel(cachedTerms) == numel(terms) && ...
    strcmp(cachedTerms{1}.type, terms{1}.type) && ...
    strcmp(cachedTerms{end}.type, terms{end}.type) && ...
    cachedTerms{1}.isEnabled == terms{1}.isEnabled && ...
    cachedTerms{end}.isEnabled == terms{end}.isEnabled;
end
