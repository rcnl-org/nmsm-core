% This function is part of the NMSM Pipeline, see file for full license.
%
% (Array of double, double) -> (Array of double)
% Applies a saturation function to muscle activations.

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Spencer Williams                                             %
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

function muscleActivations = applyActivationSaturation( ...
    muscleActivations, cornerCoefficient)
% Function based on: http://dx.doi.org/10.1016/j.fss.2005.02.016
% Higher corner coefficient makes corners sharper 
% muscleActivations = log( ...
%     (1 + exp(cornerCoefficient .* (muscleActivations))) ./ ...
%     (1 + exp(cornerCoefficient .* (muscleActivations - 1)))) .* ...
%     (1 ./ cornerCoefficient);

% This is a difference of softplus functions, softplus(x) = log(1 + exp(x)):
% (softplus(k * a) - softplus(k * (a - 1))) / k
% softplus is evaluated as max(x, 0) + log(1 + exp(-abs(x))), the same
% function written so exp never gets a positive argument. It cannot
% overflow to Inf (or give Inf - Inf = NaN) for any activation or corner
% coefficient, which the earlier exp(0.5 * k * a) form did for |a| above
% about 1420 / k.
muscleActivations = (stableSoftplus( ...
    cornerCoefficient .* muscleActivations) - stableSoftplus( ...
    cornerCoefficient .* (muscleActivations - 1))) ./ cornerCoefficient;
end

function y = stableSoftplus(x)
y = max(x, 0) + log(1 + exp(-abs(x)));
end
