% This function is part of the NMSM Pipeline, see file for full license.
%
% Converts a flat NCP design vector into muscle activations, by
% unpacking synergy weights and B-spline-interpolated commands
% (via findSynergyWeightsAndCommands.m) and combining them
% (activations = commands * weights).
%
% (Array of number, struct) -> (Array of number, Array of number, Array of number)

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
% Author(s): Claire V. Hammond                                            %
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

function [activations, weights, commands] = calcActivationsFromSynergyDesignVariables( ...
    values, inputs)
[weights, commands, ~] = findSynergyWeightsAndCommands(values, inputs);

commands2d = reshape(commands, [], inputs.numSynergies);
activations2d = commands2d * weights;
activations = permute(reshape(activations2d, inputs.numTrials, ...
    inputs.numPoints, inputs.numMuscles), [1 3 2]);
end