% This function is part of the NMSM Pipeline, see file for full license.
%
% This function sets each coupled (dependent) coordinate from its
% independent coordinate, as the model's CoordinateCouplerConstraints
% require: q_d = f(q_i), and its velocity, acceleration and (if present)
% jerk by the chain rule. The couplers come from makeKinematicConstraints,
% sorted so that in a chain the upstream coupler sets the independent
% coordinate (and its derivatives) before a downstream coupler reads it.
%
% (struct, struct) -> (struct)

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

function values = applyCoordinateCouplers(values, inputs)
couplers = valueOrAlternate(inputs, 'coordinateCouplers', {});
for i = 1 : length(couplers)
    coupler = couplers{i};
    position = values.positions(:, coupler.independentIndex);
    velocity = values.velocities(:, coupler.independentIndex);
    acceleration = values.accelerations(:, coupler.independentIndex);
    slope = evaluateCouplerFunction(coupler, position, 1);
    curvature = evaluateCouplerFunction(coupler, position, 2);

    values.positions(:, coupler.dependentIndex) = ...
        evaluateCouplerFunction(coupler, position, 0);
    values.velocities(:, coupler.dependentIndex) = slope .* velocity;
    values.accelerations(:, coupler.dependentIndex) = ...
        curvature .* velocity .^ 2 + slope .* acceleration;
    if isfield(values, 'jerks') && ~isempty(values.jerks)
        jerk = values.jerks(:, coupler.independentIndex);
        values.jerks(:, coupler.dependentIndex) = ...
            evaluateCouplerFunction(coupler, position, 3) .* ...
            velocity .^ 3 + ...
            3 * curvature .* velocity .* acceleration + slope .* jerk;
    end
end
end
