% This function is part of the NMSM Pipeline, see file for full license.
%
% Stacks the EMG splines of each trial (one per muscle, all with the same
% breaks) into one coefficient table per trial, so evaluateStackedEmgSplines
% can evaluate every muscle of a trial at once instead of calling ppval once
% per trial and muscle.
%
% (2D cell array of pp structs) -> (struct array)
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

function stacked = makeStackedEmgSplines(emgSplines)
numTrials = size(emgSplines, 1);
numMuscles = size(emgSplines, 2);
stacked = repmat(struct("breaks", [], "coefs", []), 1, numTrials);
for trial = 1 : numTrials
    [breaks, ~, numPieces, order] = unmkpp(emgSplines{trial, 1});
    coefs = zeros(numPieces * numMuscles, order);
    for muscle = 1 : numMuscles
        [muscleBreaks, muscleCoefs] = unmkpp(emgSplines{trial, muscle});
        assert(isequal(muscleBreaks, breaks), "nmsm:mtp:emgSplineBreaks", ...
            "EMG splines of one trial must share their breaks.");
        coefs((muscle - 1) * numPieces + (1 : numPieces), :) = muscleCoefs;
    end
    stacked(trial).breaks = breaks;
    stacked(trial).coefs = coefs;
end
end
