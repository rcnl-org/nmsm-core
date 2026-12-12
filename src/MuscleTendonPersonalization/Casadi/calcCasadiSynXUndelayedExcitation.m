% This function is part of the NMSM Pipeline, see file for full license.
%
% The undelayed synergy extrapolation excitation of one column, as
% calcMuscleExcitationsSynX forms it (see makeCasadiSynXColumnRecipes):
% (base * scale factor) + residual, where base is baseCommands * weights
% + offset, or emg when baseCommands is empty, and residual is
% residualCommands * weights + offset, or none when residualCommands is
% empty. baseWeights and residualWeights end with the offset. The command
% rows may be any subset of the EMG frames (with emg the same frames).
%
% (Array of number, Array of number, Array of number, number,
% Array of number, Array of number) -> (Array of number)
% returns the excitation as a column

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

function excitation = calcCasadiSynXUndelayedExcitation(baseCommands, ...
    baseWeights, emg, scaleFactor, residualCommands, residualWeights)
if isempty(baseCommands)
    excitation = emg;
else
    excitation = synergySignal(baseCommands, baseWeights);
end
% Scale factors are applied before the residual is added, as in
% calcMuscleExcitationsSynX
excitation = excitation .* scaleFactor;
if ~isempty(residualCommands)
    excitation = excitation + synergySignal(residualCommands, ...
        residualWeights);
end
end

function signal = synergySignal(commands, weightsAndOffset)
numWeights = numel(weightsAndOffset) - 1;
weights = weightsAndOffset(1 : numWeights);
signal = commands * reshape(weights, numWeights, 1) + ...
    weightsAndOffset(numWeights + 1);
end
