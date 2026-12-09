% This function is part of the NMSM Pipeline, see file for full license.
%
% Compiles JmpFastInverseKinematics.cpp, the Joint Model Personalization
% inner optimization with a Gauss-Newton inverse kinematics solver, into
% jmpFastIkMexWindows<Version>.mexw64 in this folder. The MEX file only
% works with the OpenSim version it was compiled against.
%
% compileJmpFastIkMex()                         % OpenSim 4.5
% compileJmpFastIkMex(OpenSimRoot="C:\OpenSim 4.6", Version=40600)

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

function compileJmpFastIkMex(options)
arguments
    options.OpenSimRoot (1, 1) string = "C:\OpenSim 4.5"
    options.Version (1, 1) double = 40500
end
mexFolder = fileparts(mfilename('fullpath'));
sdk = fullfile(options.OpenSimRoot, "sdk");
openSimArgs = { ...
    "-L" + fullfile(sdk, "lib"), ...
    "-L" + fullfile(sdk, "Simbody", "lib"), ...
    "-L" + fullfile(sdk, "spdlog", "lib", "spdlog"), ... % OpenSim 4.5
    "-L" + fullfile(sdk, "spdlog", "lib"), ... % OpenSim 4.6
    "-losimCommon", "-losimSimulation", "-losimAnalyses", ...
    "-losimActuators", "-losimTools", "-lSimTKcommon", "-lSimTKmath", ...
    "-lSimTKsimbody", "-lliblapack", "-llibblas", "-losimLepton", ...
    "-lspdlog", ...
    "-I" + fullfile(sdk, "include"), ...
    "-I" + fullfile(sdk, "include", "OpenSim"), ...
    "-I" + fullfile(sdk, "Simbody", "include"), ...
    "-I" + fullfile(sdk, "spdlog", "include"), ...
    "-DWIN32", "-D_WINDOWS", "-DNDEBUG"};
% OpenSim 4.6 headers need C++20
if options.Version >= 40600
    standard = '/std:c++20';
else
    standard = '/std:c++17';
end
args = [{'-R2018a', ...
    ['COMPFLAGS=$COMPFLAGS ' standard ' /utf-8 /O2 /EHsc ' ...
        '/wd4996 /D_SILENCE_ALL_CXX17_DEPRECATION_WARNINGS'], ...
    '-outdir', mexFolder, ...
    '-output', sprintf('jmpFastIkMexWindows%d', options.Version), ...
    fullfile(mexFolder, 'JmpFastInverseKinematics.cpp')}, ...
    cellfun(@char, openSimArgs, 'UniformOutput', false)];
mex(args{:});
end
