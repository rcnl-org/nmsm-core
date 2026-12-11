% This function is part of the NMSM Pipeline, see file for full license.
%
% CasADi-safe equivalent of ppval(pp, evaluationTimes - shift) for a
% scalar (one-dimensional) cubic spline, as used by
% calcEmgDataWithCommonTimeDelay and calcEmgDataWithMuscleSpecificTimeDelay
% to apply the electromechanical delay.
%
% coefficients is [numPieces x order], numeric (pp.coefs of a spline made
% from fixed data) or CasADi SX (a spline of data that depends on the
% design variables, see calcCasadiMuscleExcitationsSynX). shift is a
% number or a CasADi SX scalar.
%
% When the shift is symbolic, the piece ppval would pick depends on the
% design variables. Every piece the shift can reach (from table, see
% makeCasadiDelayedSplineTable) is evaluated and the one ppval would use is
% selected with if_else, so the value matches ppval for any shift within
% the bounds the table was made for. Each piece is evaluated with ppval's
% own nested (Horner) form.
%
% (Array of number, Array of number, struct, Array of number, number) ->
% (Array of number)
% returns the spline evaluated at the shifted times, as a column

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

function values = calcCasadiDelayedSpline(coefficients, breaks, table, ...
    evaluationTimes, shift)
breaks = reshape(breaks, [], 1);
shiftedTimes = reshape(evaluationTimes, [], 1) - shift;
if isnumeric(shift)
    % The piece is known, so no selection is needed
    pieces = findPieces(breaks, shiftedTimes);
    values = evaluatePieces(coefficients, breaks, pieces, shiftedTimes);
    return
end
values = evaluatePieces(coefficients, breaks, table.pieces(:, 1), ...
    shiftedTimes);
for candidate = 2 : size(table.pieces, 2)
    candidateValues = evaluatePieces(coefficients, breaks, ...
        table.pieces(:, candidate), shiftedTimes);
    values = if_else(shiftedTimes >= table.thresholds(:, candidate), ...
        candidateValues, values);
end
end

% ppval's nested evaluation of the given piece at each time
function values = evaluatePieces(coefficients, breaks, pieces, times)
localTimes = times - breaks(pieces);
values = coefficients(pieces, 1);
for i = 2 : size(coefficients, 2)
    values = localTimes .* values + coefficients(pieces, i);
end
end

% The piece ppval uses for each (numeric) time
function pieces = findPieces(breaks, times)
interiorBreaks = reshape(breaks(2 : end - 1), 1, []);
pieces = 1 + sum(times >= interiorBreaks, 2);
end
