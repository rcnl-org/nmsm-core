% This function is part of the NMSM Pipeline, see file for full license.
%
% Compiles the Treatment Optimization MEX functions
% (InverseDynamicsModeledValues.cpp and PointKinematicsByBody.cpp) against
% one OpenSim SDK, and names them with that SDK's version number, e.g.
% inverseDynamicsModeledValuesMexWindows40500.mexw64. See
% "Compiling MEX files.md" for the compiler setup.
%
% Example:
%   compileTreatmentOptimizationMex("C:\OpenSim 4.5", 40500)
%
% (string, number, string) -> ()
% Compiles the Treatment Optimization MEX functions for one OpenSim version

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

function compileTreatmentOptimizationMex(openSimRoot, versionNumber, ...
    windowsKitVersion)
if nargin < 3
    windowsKitVersion = "10.0.22621.0";
end
sdk = fullfile(string(openSimRoot), "sdk");
% spdlog's library moved between OpenSim versions
spdlogLib = fullfile(sdk, "spdlog", "lib", "spdlog");
if ~isfile(fullfile(spdlogLib, "spdlog.lib"))
    spdlogLib = fullfile(sdk, "spdlog", "lib");
end
mexDirectory = fileparts(mfilename("fullpath"));
sources = ["InverseDynamicsModeledValues.cpp", "PointKinematicsByBody.cpp"];
outputs = ["inverseDynamicsModeledValuesMexWindows", ...
    "pointKinematicsByBodyMexWindows"] + versionNumber;
for i = 1 : numel(sources)
    arguments = { ...
        'COMPFLAGS=/openmp /std:c++20 /utf-8 /O2 $COMPFLAGS', ...
        char(fullfile(mexDirectory, sources(i))), ...
        '-outdir', char(mexDirectory), '-output', char(outputs(i)), ...
        ['-L' char(fullfile(sdk, "lib"))], ...
        ['-L' char(fullfile(sdk, "Simbody", "lib"))], ...
        ['-L' char(spdlogLib)], ...
        '-losimCommon', '-losimSimulation', '-losimAnalyses', ...
        '-losimActuators', '-losimTools', '-lSimTKcommon', '-lSimTKmath', ...
        '-lSimTKsimbody', '-lliblapack', '-llibblas', '-losimLepton', ...
        '-lspdlog', ...
        ... % The Windows SDK comes before OpenSim/Common, whose IO.h
        ... % would otherwise be found for <io.h> (case-insensitive paths)
        ['-I' char(fullfile("C:\Program Files (x86)\Windows Kits\10\" + ...
        "Include", windowsKitVersion, "ucrt"))], ...
        ['-I' char(fullfile(sdk, "include"))], ...
        ['-I' char(fullfile(sdk, "include", "OpenSim"))], ...
        ['-I' char(fullfile(sdk, "include", "OpenSim", "Simulation"))], ...
        ['-I' char(fullfile(sdk, "Simbody", "include"))], ...
        ['-I' char(fullfile(sdk, "spdlog", "include"))], ...
        ['-I' char(fullfile(sdk, "include", "OpenSim", "Common"))], ...
        '-DWIN32', '-D_WINDOWS', '-DNDEBUG'};
    mex(arguments{:});
end
end
