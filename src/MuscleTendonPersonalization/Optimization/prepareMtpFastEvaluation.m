% This function is part of the NMSM Pipeline, see file for full license.
%
% Precomputes, once per MTP optimization round, the values that the cost
% and constraint functions would otherwise rebuild at every evaluation, and
% stores them in inputs.mtpFast. computeMuscleTendonCostFunction uses
% calcMtpModeledValuesFast when this field is present.
%
% The token identifies the round: calcMtpModeledValuesFast caches the
% stages of the last evaluation, and the token makes sure a cache from an
% earlier round (with other muscle lengths or data) is never reused.
%
% (struct) -> (struct)
% returns the inputs with the field mtpFast added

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

function inputs = prepareMtpFastEvaluation(inputs)
fast.token = tic;
fast.stackedEmgSplines = makeStackedEmgSplines(inputs.emgSplines);
fast.interpTimes = makeInterpolationTimes(inputs.emgTime);
% Same expression as calcNeuralActivations
fast.trialSpecificTimeInterval = mean(diff(inputs.emgTime, 1, 2), 2);
numMuscles = length(inputs.maxIsometricForce);
fast.cosPennationAngle = cos(inputs.pennationAngle);
% Moment arms times maximum isometric force, the first product taken in
% calcMuscleJointMoments
fast.momentArmsTimesMaxForce = inputs.momentArms .* ...
    reshape(inputs.maxIsometricForce, 1, 1, numMuscles, 1);
fast.expandedCosPennationAngle = reshape(fast.cosPennationAngle, ...
    1, 1, numMuscles, 1);
fast.maxForceTimesCosPennation = inputs.maxIsometricForce .* ...
    fast.cosPennationAngle;
if isfield(inputs, "synergyExtrapolation")
    fast.roundedEmgDataExpanded = round(inputs.emgDataExpanded, 4);
    fast.numMuscles = numMuscles;
    fast.measuredMuscleIndices = setdiff(1 : numMuscles, ...
        [inputs.synergyExtrapolation.missingEmgChannelGroups{:}]);
    % SynX refits the EMG splines at every fourth time point
    fast.synxSplineSetup = makeEmgSplineFitSetup(inputs.emgTime, ...
        1 : 4 : size(inputs.emgTime, 2));
end
inputs.mtpFast = fast;
end

% Same expression as calcEmgDataWithCommonTimeDelay and
% calcEmgDataWithMuscleSpecificTimeDelay, one row per trial
function interpTimes = makeInterpolationTimes(time)
timeIntervalInterp = linspace(0, 1, size(time, 2))';
interpTimes = zeros(size(time));
for trial = 1 : size(time, 1)
    interpTimes(trial, :) = ((time(trial, end) - time(trial, 1)) * ...
        timeIntervalInterp + time(trial, 1))';
end
end
