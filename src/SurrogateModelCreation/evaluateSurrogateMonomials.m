% This function is part of the NMSM Pipeline, see file for full license.
%
% Evaluates one muscle's surrogate model for all frames at once from the
% exponent table made by makeSurrogateMonomials. Gives the same values as
% evaluateSurrogate:
%   length            = sum over terms of c * prod(theta .^ e)
%   moment arm j      = -d(length)/d(theta_j)
%   lengthening speed = sum over j of thetaDot_j * d(length)/d(theta_j)
%
% (struct, 2D matrix, 2D matrix) -> (column, column, 2D matrix)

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

function [muscleTendonLength, muscleTendonVelocity, momentArms] = ...
    evaluateSurrogateMonomials(monomial, jointAngles, jointVelocities)
exponents = monomial.exponents;
numCoordinates = size(exponents, 2);
maxExponent = max(exponents(:));
powers = cell(1, numCoordinates);
for j = 1 : numCoordinates
    powerTable = jointAngles(:, j) .^ (0 : maxExponent);
    powers{j} = powerTable(:, exponents(:, j) + 1);
end
terms = powers{1};
for j = 2 : numCoordinates
    terms = terms .* powers{j};
end
if isfield(monomial, "derivativeCoefficients") && ...
        ~isempty(monomial.derivativeCoefficients)
    output = terms * [monomial.coefficients, ...
        monomial.derivativeCoefficients];
    muscleTendonLength = output(:, 1);
    momentArms = -output(:, 2 : end);
    muscleTendonVelocity = sum(jointVelocities(:, 1 : numCoordinates) ...
        .* output(:, 2 : end), 2);
    return
end
muscleTendonLength = terms * monomial.coefficients;
momentArms = zeros(size(jointAngles, 1), numCoordinates);
muscleTendonVelocity = zeros(size(jointAngles, 1), 1);
for j = 1 : numCoordinates
    derivative = exponents(:, j).' .* jointAngles(:, j) .^ ...
        (monomial.derivativeExponents(:, j).');
    for k = [1 : j - 1, j + 1 : numCoordinates]
        derivative = derivative .* powers{k};
    end
    lengthDerivative = derivative * monomial.coefficients;
    momentArms(:, j) = -lengthDerivative;
    muscleTendonVelocity = muscleTendonVelocity + ...
        jointVelocities(:, j) .* lengthDerivative;
end
end
