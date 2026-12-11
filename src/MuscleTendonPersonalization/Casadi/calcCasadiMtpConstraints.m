% This function is part of the NMSM Pipeline, see file for full license.
%
% CasADi-safe equivalent of calcMuscleTendonNonLinearConstraints.m: a
% smooth maximum (log-sum-exp) of each muscle's normalized fiber length
% over all trials and frames must stay below 1.3, and a smooth minimum
% above 0.3. Returns c (c <= 0), ordered as the original: the maximum
% constraint of every muscle, then the minimum constraint of every muscle.
%
% The log-sum-exp is taken relative to its largest term, which is equal
% to log(sum(exp(z))) but cannot overflow to Inf, so the derivatives stay
% finite. The original's clipping of c to -1/+1 beyond +-1000 needs fiber
% lengths that are hundreds of optimal lengths, so it is left out.
%
% normalizedFiberLength: [numFrames x numTrials*numMuscles], see
% calcCasadiMtpModeledValues
%
% (Array of number, struct) -> (Array of number)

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

function c = calcCasadiMtpConstraints(normalizedFiberLength, constants)
numMuscles = constants.numMuscles;
maximumConstraints = cell(numMuscles, 1);
minimumConstraints = cell(numMuscles, 1);
for muscle = 1 : numMuscles
    lengths = normalizedFiberLength(:, muscle : numMuscles : end);
    lengths = reshape(lengths, numel(lengths), 1);
    maximumConstraints{muscle} = logSumExp(500 * (lengths - 1.3)) / 500;
    minimumConstraints{muscle} = logSumExp(500 * (0.3 - lengths)) / 500;
end
c = [vertcat(maximumConstraints{:}); vertcat(minimumConstraints{:})];
end

function value = logSumExp(z)
if isa(z, 'casadi.SX')
    largest = mmax(z);
else
    largest = max(z);
end
value = largest + log(sum(exp(z - largest), 1));
end
