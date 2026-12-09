% This function is part of the NMSM Pipeline, see file for full license.
%
% Returns the name of the Joint Model Personalization inner optimization
% MEX file (JmpFastInverseKinematics.cpp) for the running OpenSim version,
% or "" when the MATLAB implementation must be used:
%   - not Windows, or no MEX file compiled for this OpenSim version,
%   - on a thread-based parallel pool worker (MEX files are not allowed),
%   - the environment variable NMSM_DISABLE_MEX is "1".
%
% () -> (string)

% ----------------------------------------------------------------------- %
% The NMSM Pipeline is a toolkit for model personalization and treatment  %
% optimization of neuromusculoskeletal models through OpenSim. See        %
% nmsm.rice.edu and the NOTICE file for more information. The             %
% NMSM Pipeline is developed at Rice University and supported by the US   %
% National Institutes of Health (R01 EB030520).                           %
%                                                                         %
% Copyright (c) 2021 Rice University and the Authors                      %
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

function name = getJmpFastIkMex()
persistent version
name = "";
if ~isequal(mexext, 'mexw64') || getenv("NMSM_DISABLE_MEX") == "1" || ...
        isThreadBasedWorker()
    return
end
if isempty(version)
    version = getOpenSimVersion();
end
% Each MEX file only works with the OpenSim version it was compiled
% against.
if version >= 40600
    name = "jmpFastIkMexWindows40600";
elseif version >= 40500 && version < 40501
    name = "jmpFastIkMexWindows40500";
end
if name ~= "" && exist(name, 'file') ~= 3
    name = "";
end
end

% getCurrentTask errors on thread-based pool workers only (it returns [] on
% the client and a task on process-based workers).
function output = isThreadBasedWorker()
output = false;
if exist('getCurrentTask', 'file')
    try
        getCurrentTask();
    catch
        output = true;
    end
end
end
