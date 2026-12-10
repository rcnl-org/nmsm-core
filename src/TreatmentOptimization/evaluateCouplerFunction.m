% This function is part of the NMSM Pipeline, see file for full license.
%
% This function evaluates a coordinate coupler's function, or its first,
% second or third derivative (order 1, 2, 3), at the independent
% coordinate's positions. The coupler comes from makeKinematicConstraints,
% which fits the function as a polynomial in (q - center) / width. The
% polynomial is evaluated by Horner's rule, so unlike polyval it also
% accepts CasADi symbolic inputs.
%
% (struct, Array of number, number) -> (Array of number)

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2026 Rice University and the Authors                      %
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

function value = evaluateCouplerFunction(coupler, position, order)
coefficients = coupler.coefficients{order + 1};
x = (position - coupler.center) / coupler.width;
value = coefficients(1) + 0 * x;
for i = 2 : length(coefficients)
    value = value .* x + coefficients(i);
end
end
