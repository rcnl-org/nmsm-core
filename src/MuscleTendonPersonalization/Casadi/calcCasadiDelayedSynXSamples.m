% This function is part of the NMSM Pipeline, see file for full license.
%
% The time-delayed synergy extrapolation excitation of one muscle in one
% trial: the spline of the excitation samples (every fourth EMG frame, as
% createEmgSignals splines them) evaluated at the delayed times. A
% not-a-knot spline's coefficients are linear in its data, so they are
% splineMatrices{order} * samples (see prepareCasadiMtpConstants), and the
% delay is applied exactly by calcCasadiDelayedSpline.
%
% (Array of number, Cell, Array of number, struct, Array of number,
% number) -> (Array of number)
% returns the delayed excitation as a column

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

function delayed = calcCasadiDelayedSynXSamples(samples, splineMatrices, ...
    breaks, table, interpolationTimes, shift)
coefficients = [];
for order = 1 : numel(splineMatrices)
    coefficients = [coefficients, splineMatrices{order} * samples]; %#ok<AGROW>
end
delayed = calcCasadiDelayedSpline(coefficients, breaks, table, ...
    interpolationTimes, shift);
end
