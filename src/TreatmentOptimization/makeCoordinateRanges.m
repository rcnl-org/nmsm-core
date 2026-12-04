% This function is part of the NMSM Pipeline, see file for full license.
%
% This function reads the clamped ranges of the model's state coordinates so
% that makeOptimalControlBounds can limit the position state bounds to them,
% and warns when the tracked or initial guess data leave a clamped range.
% Coordinates that are not clamped, or all coordinates when
% <enforce_coordinate_ranges> is false, get an unbounded range.
%
% (struct) -> (struct)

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

function inputs = makeCoordinateRanges(inputs)
inputs = findStatesCoordinateRanges(inputs);
if valueOrAlternate(inputs, 'enforceCoordinateRanges', true)
    warnOnRangeViolations(inputs, inputs.experimentalJointAngles, ...
        inputs.coordinateNames, "tracked");
    warnOnRangeViolations(inputs, inputs.initialJointAngles, ...
        inputs.initialCoordinateNames, "initial guess");
end
end

function inputs = findStatesCoordinateRanges(inputs)
numStates = length(inputs.statesCoordinateNames);
inputs.statesCoordinateRangeMin = -inf(1, numStates);
inputs.statesCoordinateRangeMax = inf(1, numStates);
if ~valueOrAlternate(inputs, 'enforceCoordinateRanges', true)
    return
end
coordinateSet = inputs.model.getCoordinateSet();
for i = 1 : numStates
    name = char(inputs.statesCoordinateNames(i));
    if coordinateSet.contains(name) && coordinateSet.get(name).get_clamped()
        inputs.statesCoordinateRangeMin(i) = ...
            coordinateSet.get(name).getRangeMin();
        inputs.statesCoordinateRangeMax(i) = ...
            coordinateSet.get(name).getRangeMax();
    end
end
end

function warnOnRangeViolations(inputs, jointAngles, coordinateNames, ...
    dataName)
coordinateSet = inputs.model.getCoordinateSet();
for i = 1 : length(coordinateNames)
    name = char(coordinateNames(i));
    if ~coordinateSet.contains(name) || ...
            ~coordinateSet.get(name).get_clamped()
        continue
    end
    rangeMin = coordinateSet.get(name).getRangeMin();
    rangeMax = coordinateSet.get(name).getRangeMax();
    violation = max([rangeMin - min(jointAngles(:, i)), ...
        max(jointAngles(:, i)) - rangeMax]);
    if violation > 1e-6
        if any(strcmp(inputs.statesCoordinateNames, name))
            consequence = "The optimized motion is held inside the range.";
        else
            consequence = "It is not a state, so it is not changed.";
        end
        warning("The %s data of %s leave its clamped range " + ...
            "[%g, %g] by up to %g. %s", dataName, name, rangeMin, ...
            rangeMax, violation, consequence)
    end
end
end
