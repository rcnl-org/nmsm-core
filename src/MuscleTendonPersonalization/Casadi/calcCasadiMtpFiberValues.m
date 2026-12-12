% This function is part of the NMSM Pipeline, see file for full license.
%
% CasADi-safe (2-D only) normalized fiber lengths and velocities (Meyer
% 2017 equations 2 and 3) and the passive force-length, active
% force-length and force-velocity multipliers, as in calcMtpModeledValues.
%
% constants.muscleTendonLength and constants.muscleTendonVelocity are
% [numFrames x numColumns]; column k belongs to muscle
% constants.muscleOfColumn(k). calcCasadiMtpModeledValues calls this for
% every column at once, makeCasadiMtpColumnFunctions for a single column
% (one muscle, scalar muscle properties).
%
% (struct, struct, struct) -> (struct)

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

function fiberValues = calcCasadiMtpFiberValues(values, inputs, constants)
muscles = constants.muscleOfColumn;
numFrames = constants.numFrames;
optimalFiberLength = toRow(inputs.optimalFiberLength);
tendonSlackLength = toRow(inputs.tendonSlackLength);
cosPennation = cos(toRow(inputs.pennationAngle));
scaledOptimalFiberLength = optimalFiberLength .* ...
    values.optimalFiberLengthScaleFactors;
scaledTendonSlackLength = tendonSlackLength .* ...
    values.tendonSlackLengthScaleFactors;
lengthDenominator = scaledOptimalFiberLength .* cosPennation;
velocityDenominator = inputs.vMaxFactor .* scaledOptimalFiberLength .* ...
    cosPennation;
fiberValues.normalizedFiberLength = (constants.muscleTendonLength - ...
    repmat(scaledTendonSlackLength(muscles), numFrames, 1)) ./ ...
    repmat(lengthDenominator(muscles), numFrames, 1);
fiberValues.normalizedFiberVelocity = constants.muscleTendonVelocity ./ ...
    repmat(velocityDenominator(muscles), numFrames, 1);
fiberValues.passiveForceMultiplier = passiveForceLengthCurve( ...
    fiberValues.normalizedFiberLength);
fiberValues.activeForceMultiplier = activeForceLengthCurve( ...
    fiberValues.normalizedFiberLength);
fiberValues.velocityForceMultiplier = forceVelocityCurve( ...
    fiberValues.normalizedFiberVelocity);
end

% reshape(x, 1, []) for numbers and CasADi SX alike
function row = toRow(x)
row = reshape(x, 1, numel(x));
end
