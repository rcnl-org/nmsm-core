% This function is part of the NMSM Pipeline, see file for full license.
%
% Returns the positions of the muscles that are not in a missing EMG
% channel group (the muscles with measured EMG) when synergy extrapolation
% is used. During optimization it reads the indices precomputed by
% prepareMtpFastEvaluation instead of recomputing them.
%
% (struct, number) -> (row vector)
% returns the measured muscle indices among numMuscles muscles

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

function indices = getSynxMeasuredMuscleIndices(experimentalData, numMuscles)
if isfield(experimentalData, "mtpFast") && ...
        isfield(experimentalData.mtpFast, "measuredMuscleIndices") && ...
        experimentalData.mtpFast.numMuscles == numMuscles
    indices = experimentalData.mtpFast.measuredMuscleIndices;
else
    indices = setdiff(1 : numMuscles, ...
        [experimentalData.synergyExtrapolation.missingEmgChannelGroups{:}]);
end
end
