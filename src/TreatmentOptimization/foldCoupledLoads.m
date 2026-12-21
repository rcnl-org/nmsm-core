% This function is part of the NMSM Pipeline, see file for full license.
%
% This function moves the generalized load of each coupled (dependent)
% coordinate onto its independent coordinate. With q_d = f(q_i), virtual
% work gives the load on the independent coordinate as
% tau_i + f'(q_i) * tau_d, and the dependent coordinate's load is carried
% by the coupler constraint, so it is set to zero. loadType selects the
% load columns: "inverseDynamics" (inverseDynamicsMomentLabels order) or
% "muscle" (surrogateModelCoordinateNames order). Positions are in
% coordinateNames order.
%
% (2D array, cell, 2D array, string) -> (2D array)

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

function loads = foldCoupledLoads(loads, couplers, positions, loadType)
% In a chain, downstream couplers are folded first, so the load reaches the
% first independent coordinate. Couplers of one level keep their order.
[~, order] = sort(-cellfun(@(coupler) coupler.level, couplers));
for i = order(:)'
    coupler = couplers{i};
    if loadType == "muscle"
        dependentIndex = coupler.dependentMuscleIndex;
        independentIndex = coupler.independentMuscleIndex;
    else
        dependentIndex = coupler.dependentLoadIndex;
        independentIndex = coupler.independentLoadIndex;
    end
    if dependentIndex == 0 || independentIndex == 0 || ...
            isempty(loads)
        continue
    end
    slope = evaluateCouplerFunction(coupler, ...
        positions(:, coupler.independentIndex), 1);
    loads(:, independentIndex) = loads(:, independentIndex) + ...
        slope .* loads(:, dependentIndex);
    loads(:, dependentIndex) = 0;
end
end
