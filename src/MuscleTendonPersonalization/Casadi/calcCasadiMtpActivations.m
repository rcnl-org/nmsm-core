% This function is part of the NMSM Pipeline, see file for full license.
%
% CasADi-safe (2-D only) muscle activation dynamics of
% calcMtpModeledValues: calcNeuralActivations (Meyer 2017 equations 5 to
% 7) and calcMuscleActivations (equation 8).
%
% excitations is [numEmgFrames x numColumns] with the padded EMG frames;
% the result is [numFrames x numColumns], without the padding frames.
% Column k belongs to muscle constants.muscleOfColumn(k) and uses the time
% step constants.timeIntervalOfColumn(k). calcCasadiMtpModeledValues calls
% this for every column at once, makeCasadiMtpColumnFunctions for a single
% column (one muscle, scalar time constants).
%
% (Array of number, Array of number, Array of number, struct) ->
% (Array of number)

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

function muscleActivations = calcCasadiMtpActivations(excitations, ...
    activationTimeConstants, activationNonlinearityConstants, constants)
neuralActivations = calcNeuralActivations2d(excitations, ...
    activationTimeConstants, constants);
muscleActivations = calcMuscleActivations2d(neuralActivations, ...
    activationNonlinearityConstants, constants);
end

% calcNeuralActivations: Meyer 2017 equations 5 to 7, one frame at a time
function neuralActivations = calcNeuralActivations2d(excitations, ...
    activationTimeConstants, constants)
muscles = constants.muscleOfColumn;
activationTimeConstants = activationTimeConstants / 100;
deactivationTimeConstants = 4 * activationTimeConstants;
inverseDeactivationTimeConstants = 1 ./ deactivationTimeConstants;
differenceOfTimeConstants = (1 ./ activationTimeConstants) - ...
    inverseDeactivationTimeConstants;
inverseDeactivationTimeConstants = inverseDeactivationTimeConstants( ...
    muscles);
differenceOfTimeConstants = differenceOfTimeConstants(muscles);
twiceTimeInterval = 2 * constants.timeIntervalOfColumn;
numEmgFrames = constants.numEmgFrames;
frames = cell(numEmgFrames, 1);
frames{1} = zeros(1, numel(muscles));
frames{2} = zeros(1, numel(muscles));
for j = 3 : numEmgFrames
    excitation = excitations(j, :);
    finiteDifferenceTimeConstants = twiceTimeInterval .* ...
        (differenceOfTimeConstants .* excitation + ...
        inverseDeactivationTimeConstants);
    finiteDifferenceDenominator = finiteDifferenceTimeConstants + 3;
    finiteDifferenceNumerator = finiteDifferenceTimeConstants .* ...
        excitation + 4 * frames{j - 1} - frames{j - 2};
    frames{j} = finiteDifferenceNumerator ./ finiteDifferenceDenominator;
end
neuralActivations = vertcat(frames{constants.numPaddingFrames + 1 : ...
    numEmgFrames - constants.numPaddingFrames});
% Remove negative neural activations
if isa(neuralActivations, 'casadi.SX')
    neuralActivations = fmax(neuralActivations, 0);
else
    neuralActivations = max(neuralActivations, 0);
end
end

% calcMuscleActivations: Meyer 2017 equation 8
function muscleActivations = calcMuscleActivations2d(neuralActivations, ...
    activationNonlinearity, constants)
g = [29.280183270562596 4.107869238218326 1.000004740962477 ...
    -7.623282868703527 17.227022969058535 0.884220539986325];
expandedActivationNonlinearity = repmat(activationNonlinearity( ...
    constants.muscleOfColumn), size(neuralActivations, 1), 1);
denominator = g(1) * (neuralActivations + g(6)) .^ g(5) + g(2);
bracketed = (g(4) ./ denominator) + g(3);
muscleActivations = (1 - expandedActivationNonlinearity) .* ...
    neuralActivations + expandedActivationNonlinearity .* bracketed;
end
