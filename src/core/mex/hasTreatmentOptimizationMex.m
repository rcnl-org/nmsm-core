% This function is part of the NMSM Pipeline, see file for full license.
%
% Returns true when the Treatment Optimization MEX functions
% (inverseDynamicsModeledValuesMexWindows and
% pointKinematicsByBodyMexWindows) are available for this OpenSim version.
% They are built for OpenSim 4.5.0 (40500) and 4.6 (40600, used for later
% versions as well). Other versions use the older MEX functions, which do
% not return hindfoot kinematics.
%
% (number) -> (logical)
% Returns whether the Treatment Optimization MEX functions can be used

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

function available = hasTreatmentOptimizationMex(version)
available = isequal(mexext, 'mexw64') && ...
    (version == 40500 || version >= 40600);
end
