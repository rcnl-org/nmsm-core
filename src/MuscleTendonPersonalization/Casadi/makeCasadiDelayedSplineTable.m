% This function is part of the NMSM Pipeline, see file for full license.
%
% Lists, for every evaluation time, the spline pieces that ppval could
% select when the spline is evaluated at (evaluation time - shift) with
% the shift anywhere in [minimumShift, maximumShift]. This is what lets
% calcCasadiDelayedSpline evaluate a spline at a symbolic time delay: the
% piece ppval would choose depends on the delay, so every reachable piece
% is built and the right one is picked with if_else.
%
% Pieces are chosen exactly as ppval chooses them: piece p covers
% [breaks(p), breaks(p + 1)), the first piece also extends to -Inf and the
% last to +Inf (extrapolation). The shifted time is computed the same way
% here and in calcCasadiDelayedSpline, and floating-point subtraction is
% monotone, so the pieces at the two bounds enclose every piece a shift
% within the bounds reaches. fmincon's interior-point algorithm keeps the
% delays within their bounds; beyond them the nearest candidate piece is
% extended, which is still a smooth continuation of the spline.
%
% table.pieces      [numTimes x numCandidates] piece indices, ascending
% table.thresholds  [numTimes x numCandidates] lower break of each piece,
%                   Inf where the candidate is not reachable for that time
%                   (column 1 is the fallback and is never compared)
%
% (Array of number, Array of number, number, number) -> (struct)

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

function table = makeCasadiDelayedSplineTable(breaks, evaluationTimes, ...
    minimumShift, maximumShift)
breaks = reshape(breaks, 1, []);
evaluationTimes = reshape(evaluationTimes, [], 1);
numPieces = numel(breaks) - 1;
lowestPiece = findPpvalPiece(breaks, evaluationTimes - maximumShift);
highestPiece = findPpvalPiece(breaks, evaluationTimes - minimumShift);
numCandidates = max(highestPiece - lowestPiece) + 1;
offsets = 0 : numCandidates - 1;
pieces = lowestPiece + offsets;
isReachable = pieces <= highestPiece;
pieces = min(pieces, numPieces);
thresholds = breaks(pieces);
% A column vector of times gives a column of thresholds even when there is
% only one time
thresholds = reshape(thresholds, size(pieces));
thresholds(~isReachable) = Inf;
table.pieces = pieces;
table.thresholds = thresholds;
end

% The piece ppval evaluates for each time: the number of interior breaks
% at or below the time, plus one
function pieces = findPpvalPiece(breaks, times)
interiorBreaks = breaks(2 : end - 1);
pieces = 1 + sum(times >= interiorBreaks, 2);
end
