% This function is part of the NMSM Pipeline, see file for full license.
%
% Precomputes, for each trial, the parts of a not-a-knot cubic spline fit
% (MATLAB's spline) that depend only on the knot times, so that
% fitStackedEmgSplines can refit the EMG splines of all muscles at each
% evaluation. knotIndices selects the knots from each trial's time row.
%
% (2D matrix, row vector) -> (struct array)
% returns one struct per trial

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

function setup = makeEmgSplineFitSetup(emgTime, knotIndices)
setup = repmat(struct("knotIndices", knotIndices, "x", [], "dx", [], ...
    "x31", [], "xn", [], "c", [], "useSpline", false), ...
    1, size(emgTime, 1));
for trial = 1 : size(emgTime, 1)
    x = emgTime(trial, knotIndices);
    setup(trial).x = x;
    n = numel(x);
    % fitStackedEmgSplines repeats spline's steps for at least 4 sorted
    % knots without NaN; anything else is left to spline itself
    if n < 4 || anynan(x) || ~issorted(x, "strictascend")
        setup(trial).useSpline = true;
        continue
    end
    % Same expressions as spline (not-a-knot end conditions)
    dx = diff(x);
    x31 = x(3) - x(1);
    xn = x(n) - x(n - 2);
    dxt = dx(:);
    setup(trial).dx = dx;
    setup(trial).x31 = x31;
    setup(trial).xn = xn;
    setup(trial).c = spdiags([[x31; dxt(1 : n - 2); 0] ...
        [dxt(2); 2 * (dxt(2 : n - 1) + dxt(1 : n - 2)); dxt(n - 2)] ...
        [0; dxt(2 : n - 1); xn]], [-1 0 1], n, n);
end
end
