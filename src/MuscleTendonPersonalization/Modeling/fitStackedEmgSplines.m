% This function is part of the NMSM Pipeline, see file for full license.
%
% Fits a not-a-knot cubic spline to each trial and muscle of emgData at the
% knots given by makeEmgSplineFitSetup, and returns them stacked for
% evaluateStackedEmgSplines. The coefficients are the same as those of
% spline(x, y) called for each trial and muscle (as createEmgSignals in
% calcMuscleExcitationsSynX does): spline's steps are repeated for all
% muscles at once, except the tridiagonal solve, which is done one muscle
% at a time exactly as spline does it for a single curve.
%
% (3D matrix, struct array) -> (struct array)
% returns one struct per trial with fields breaks and coefs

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

function stacked = fitStackedEmgSplines(emgData, setup)
numMuscles = size(emgData, 2);
stacked = repmat(struct("breaks", [], "coefs", []), 1, size(emgData, 1));
for trial = 1 : size(emgData, 1)
    trialSetup = setup(trial);
    y = reshape(emgData(trial, :, trialSetup.knotIndices), numMuscles, []);
    if trialSetup.useSpline
        stacked(trial) = fitWithSpline(trialSetup.x, y);
    else
        stacked(trial) = fitNotAKnot(trialSetup, y);
    end
end
end

function stacked = fitNotAKnot(setup, y)
x = setup.x;
dx = setup.dx;
x31 = setup.x31;
xn = setup.xn;
[numMuscles, n] = size(y);
dd = ones(numMuscles, 1);
% spline
divdif = diff(y, [], 2) ./ dx(dd, :);
b = zeros(numMuscles, n);
b(:, 2 : n - 1) = 3 * (dx(dd, 2 : n - 1) .* divdif(:, 1 : n - 2) + ...
    dx(dd, 1 : n - 2) .* divdif(:, 2 : n - 1));
b(:, 1) = ((dx(1) + 2 * x31) * dx(2) * divdif(:, 1) + dx(1) ^ 2 * ...
    divdif(:, 2)) / x31;
b(:, n) = (dx(n - 1) ^ 2 * divdif(:, n - 2) + (2 * xn + dx(n - 1)) * ...
    dx(n - 2) * divdif(:, n - 1)) / xn;
s = zeros(numMuscles, n);
mmdflag = spparms("autommd");
spparms("autommd", 0);
restore = onCleanup(@() spparms("autommd", mmdflag));
for muscle = 1 : numMuscles
    s(muscle, :) = b(muscle, :) / setup.c;
end
clear restore
% pwch
dxd = repmat(dx, numMuscles, 1);
dzzdx = (divdif - s(:, 1 : n - 1)) ./ dxd;
dzdxdx = (s(:, 2 : n) - divdif) ./ dxd;
% Stacked muscle by muscle (makeStackedEmgSplines layout)
stacked.breaks = x;
stacked.coefs = [reshape(((dzdxdx - dzzdx) ./ dxd)', [], 1), ...
    reshape((2 * dzzdx - dzdxdx)', [], 1), ...
    reshape(s(:, 1 : n - 1)', [], 1), reshape(y(:, 1 : n - 1)', [], 1)];
end

function stacked = fitWithSpline(x, y)
numMuscles = size(y, 1);
splines = cell(1, numMuscles);
for muscle = 1 : numMuscles
    splines{muscle} = spline(x, y(muscle, :));
end
stacked = makeStackedEmgSplines(splines);
end
