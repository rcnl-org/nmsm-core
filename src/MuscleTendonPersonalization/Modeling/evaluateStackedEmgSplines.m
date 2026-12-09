% This function is part of the NMSM Pipeline, see file for full license.
%
% Evaluates the EMG splines of every trial and muscle, shifted by the
% electromechanical delays, on each trial's time grid. It gives the same
% values as calcEmgDataWithCommonTimeDelay and
% calcEmgDataWithMuscleSpecificTimeDelay (the same bin search and Horner
% steps as ppval), but evaluates all muscles of a trial at once.
%
% stackedSplines comes from makeStackedEmgSplines, or from
% fitStackedEmgSplines for splines refit at each evaluation. interpTimes is
% numTrials x numFrames (makeEmgInterpolationTimes). timeDelay is a scalar
% (shared delay) or 1 x numMuscles, in seconds.
%
% (struct array, 2D matrix, number or row vector) -> (3D matrix)
% returns numTrials x numMuscles x numFrames time-delayed EMG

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

function emg = evaluateStackedEmgSplines(stackedSplines, interpTimes, ...
    timeDelay)
numTrials = numel(stackedSplines);
numFrames = size(interpTimes, 2);
numMuscles = size(stackedSplines(1).coefs, 1) / ...
    (numel(stackedSplines(1).breaks) - 1);
emg = zeros(numTrials, numMuscles, numFrames);
sharedDelay = isscalar(timeDelay);
for trial = 1 : numTrials
    breaks = stackedSplines(trial).breaks;
    coefs = stackedSplines(trial).coefs;
    numPieces = numel(breaks) - 1;
    % numFrames x 1 for a shared delay, numFrames x numMuscles otherwise
    queryTimes = interpTimes(trial, :)' - timeDelay;
    [~, piece] = histc(queryTimes, [-inf, breaks(2 : numPieces), inf]);
    % (reshape: indexing the row of breaks with a column gives a row)
    localTimes = queryTimes - reshape(breaks(piece), size(piece));
    if sharedDelay
        localTimes = repmat(localTimes, 1, numMuscles);
    end
    % row of each frame's piece in the stacked coefficients of each muscle
    piece = piece + (0 : numMuscles - 1) * numPieces;
    values = coefs(piece, 1);
    for i = 2 : size(coefs, 2)
        values = localTimes(:) .* values + coefs(piece, i);
    end
    emg(trial, :, :) = reshape(values, numFrames, numMuscles)';
end
end
