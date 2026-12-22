% This function is part of the NMSM Pipeline, see file for full license.
%
%
%
% (Array of double, struct, struct) -> (struct)
% Optimize ground contact parameters according to Jackson et al. (2016)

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

function error = calcSpringConstantsErrorFromNeighbors(springConstants, ...
    gaussianWeights)
% Weights are frames x springs x neighbors. Every frame and spring is
% summed at once, one neighbor at a time, in the same order as summing
% each frame and spring separately.
totalNeighborSpringValue = zeros(size(gaussianWeights, [1 2]));
totalNeighborWeight = zeros(size(gaussianWeights, [1 2]));
for k = 1:size(gaussianWeights, 3)
    totalNeighborSpringValue = totalNeighborSpringValue + ...
        gaussianWeights(:, :, k) * springConstants(k);
    totalNeighborWeight = totalNeighborWeight + gaussianWeights(:, :, k);
end
error = reshape(springConstants, 1, []) - ...
    (totalNeighborSpringValue ./ totalNeighborWeight);
% Ordered by frame, then spring
error = reshape(error', 1, []);
end
