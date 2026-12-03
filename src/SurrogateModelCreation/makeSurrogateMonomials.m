% This function is part of the NMSM Pipeline, see file for full license.
%
% Converts each surrogate muscle's polynomial functions into an exponent
% table so the surrogate can be evaluated for all frames at once with
% evaluateSurrogateMonomials. Each length term made by
% getPolynomialExpressions is a monomial with coefficient 1, so its
% exponents are found exactly by evaluating it at 1 and 2. Muscles whose
% table does not reproduce the original functions get an empty entry and
% keep using evaluateSurrogate.
%
% (Cell of function handles, Array of number) -> (Cell of struct)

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

function monomials = makeSurrogateMonomials(surrogateMuscles, numArgs)
monomials = cell(1, length(surrogateMuscles));
for i = 1 : length(surrogateMuscles)
    try
        monomials{i} = makeMuscleMonomials(surrogateMuscles{i}, ...
            numArgs(i * 3 - 2 : i * 3));
    catch
        monomials{i} = [];
    end
end
end

function monomial = makeMuscleMonomials(surrogateMuscle, numArgs)
monomial = [];
info = functions(surrogateMuscle);
workspace = info.workspace{1};
lengthFn = workspace.polynomialMuscleTendonLengths;
velocityFn = workspace.polynomialMuscleTendonVelocities;
momentArmFn = workspace.polynomialMomentArms;
coefficients = workspace.coefficients;
if iscell(coefficients)
    coefficients = coefficients{workspace.i};
end
numCoordinates = numArgs(1);
if numArgs(2) ~= 2 * numCoordinates || numArgs(3) ~= numCoordinates
    return
end
atOnes = callWithArgs(lengthFn, ones(1, numCoordinates));
if any(atOnes ~= 1) || length(atOnes) ~= length(coefficients)
    return
end
exponents = zeros(length(atOnes), numCoordinates);
for j = 1 : numCoordinates
    point = ones(1, numCoordinates);
    point(j) = 2;
    exponents(:, j) = log2(callWithArgs(lengthFn, point)).';
end
if any(exponents(:) < 0) || any(exponents(:) ~= round(exponents(:)))
    return
end
monomial.exponents = exponents;
monomial.coefficients = coefficients(:);
monomial.derivativeExponents = max(exponents - 1, 0);
monomial.derivativeCoefficients = makeDerivativeCoefficients( ...
    exponents, coefficients(:));
% Check the table against the original functions at random points
angles = 0.5 * rand(3, numCoordinates) - 0.25;
velocities = 4 * rand(3, numCoordinates) - 2;
[length1, velocity1, momentArms1] = ...
    evaluateSurrogateMonomials(monomial, angles, velocities);
for k = 1 : size(angles, 1)
    length2 = callWithArgs(lengthFn, angles(k, :)) * coefficients;
    velocity2 = callWithArgs(velocityFn, ...
        [angles(k, :) velocities(k, :)]) * coefficients;
    momentArms2 = (callWithArgs(momentArmFn, angles(k, :)) * coefficients).';
    if ~isClose(length1(k), length2) || ~isClose(velocity1(k), velocity2) ...
            || ~isClose(momentArms1(k, :), momentArms2)
        monomial = [];
        return
    end
end
end

% d(length)/d(theta_j) is a sum of lower-degree monomials. When each of
% them is also a length term, the derivative is the length terms times a
% coefficient column, so length and all derivatives come from one matrix
% product. Returns [] when a lower-degree monomial is missing.
function derivativeCoefficients = makeDerivativeCoefficients( ...
    exponents, coefficients)
numTerms = size(exponents, 1);
derivativeCoefficients = zeros(numTerms, size(exponents, 2));
for j = 1 : size(exponents, 2)
    hasTheta = exponents(:, j) > 0;
    lowered = exponents(hasTheta, :);
    lowered(:, j) = lowered(:, j) - 1;
    [found, location] = ismember(lowered, exponents, "rows");
    if ~all(found)
        derivativeCoefficients = [];
        return
    end
    derivativeCoefficients(:, j) = accumarray(location, ...
        coefficients(hasTheta) .* exponents(hasTheta, j), [numTerms 1]);
end
end

function output = callWithArgs(fn, args)
args = num2cell(args);
output = fn(args{:});
end

function close = isClose(a, b)
close = isequal(size(a), size(b)) && ...
    all(abs(a - b) <= 1e-9 * max(1, max(abs(b))));
end
