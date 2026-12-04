% This function is part of the NMSM Pipeline, see file for full license.
%
% Returns the name of the compiled model personalization MEX function for
% the given tool ("jmp", "gcp", "mtp" or "ncp") that matches the OpenSim
% version MATLAB has loaded, or "" if there is none, in which case the
% caller uses its MATLAB implementation. Set the environment variable
% NMSM_DISABLE_MEX to 1 to always use the MATLAB implementations.
%
% MTP and NCP MEX files do not call OpenSim, so they are used with any
% OpenSim version. MATLAB does not allow MEX functions on thread-based
% parallel pool workers, so there it also returns "".
%
% (string) -> (string)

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

function name = getModelPersonalizationMex(tool)
persistent version
name = "";
if ~isequal(mexext, 'mexw64') || getenv("NMSM_DISABLE_MEX") == "1" || ...
        isThreadBasedWorker()
    return
end
switch tool
    case "jmp"
        base = "jmpInnerOptimizationMexWindows";
    case "gcp"
        base = "gcpModeledValuesMexWindows";
    case "mtp"
        name = "mtpModeledValuesMexWindows";
    case "ncp"
        name = "ncpModeledValuesMexWindows";
    otherwise
        error("Unknown model personalization MEX tool: %s", tool)
end
if name ~= ""
    if exist(name, 'file') ~= 3
        name = "";
    end
    return
end
if isempty(version)
    version = getOpenSimVersion();
end
% Each OpenSim MEX file only works with the OpenSim version it was
% compiled against.
if version >= 40600
    name = base + "40600";
elseif version >= 40500 && version < 40501
    name = base + "40500";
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
