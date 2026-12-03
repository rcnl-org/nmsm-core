% This function is part of the NMSM Pipeline, see file for full license.
%
% Same as evaluateGcvSplines with 0-based column indices, but remembers
% values already evaluated at the same times. GPOPS-II evaluates tracking
% terms at the same off-grid sample times on many calls in a row, and each
% tracking term asks for its own columns, so most requests repeat. Values
% are kept for the last few time vectors of each spline set and
% derivative order.
%
% (GCVSplineSet, Array of number, Array of number, number) -> (2D matrix)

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

function values = evaluateGcvSplinesCached(splineSet, columnIndices, ...
    time, derivative)
if nargin < 4
    derivative = 0;
end
persistent entries
maxEntries = 8;
if isempty(entries)
    entries = struct("splineSet", {}, "derivative", {}, "time", {}, ...
        "values", {}, "evaluated", {});
end
time = time(:);
match = 0;
for k = 1 : length(entries)
    if entries(k).derivative == derivative && ...
            isequal(entries(k).time, time) && ...
            isequal(entries(k).splineSet, splineSet)
        match = k;
        break
    end
end
if match == 0
    numColumns = splineSet.getSize();
    entry.splineSet = splineSet;
    entry.derivative = derivative;
    entry.time = time;
    entry.values = zeros(length(time), numColumns);
    entry.evaluated = false(1, numColumns);
    entries = [entry, entries(1 : min(end, maxEntries - 1))];
    match = 1;
end
missing = columnIndices(~entries(match).evaluated(columnIndices + 1));
if ~isempty(missing)
    missing = unique(missing);
    entries(match).values(:, missing + 1) = evaluateGcvSplines( ...
        splineSet, missing, time, derivative);
    entries(match).evaluated(missing + 1) = true;
end
values = entries(match).values(:, columnIndices + 1);
end
