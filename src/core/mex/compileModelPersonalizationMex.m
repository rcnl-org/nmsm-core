% This function is part of the NMSM Pipeline, see file for full license.
%
% Compiles the model personalization MEX files (JMP, GCP, MTP and NCP)
% against an OpenSim SDK on Windows. The output files are named
% <name>MexWindows<version>.mexw64 and placed in src/core/mex, where
% <version> is the getOpenSimVersion() style number of the SDK, e.g. 40500.
% See "Compiling MEX files.md" for compiler set up.
%
% compileModelPersonalizationMex()
% compileModelPersonalizationMex(OpenSimRoot="C:\OpenSim 4.5", ...
%     Version=40500, Names=["jmp" "gcp"])
%
% (string, number, Array of string) -> (None)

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

function compileModelPersonalizationMex(options)
arguments
    options.OpenSimRoot (1, 1) string = "C:\OpenSim 4.5"
    options.Version (1, 1) double = 40500
    options.Names (1, :) string = ["jmp" "gcp" "mtp" "ncp"]
end
mexFolder = fileparts(mfilename('fullpath'));
sources = dictionary( ...
    "jmp", "JmpInnerOptimization.cpp", ...
    "gcp", "GcpModeledValues.cpp", ...
    "mtp", "MtpModeledValues.cpp", ...
    "ncp", "NcpModeledValues.cpp");
outputs = dictionary( ...
    "jmp", "jmpInnerOptimizationMexWindows", ...
    "gcp", "gcpModeledValuesMexWindows", ...
    "mtp", "mtpModeledValuesMexWindows", ...
    "ncp", "ncpModeledValuesMexWindows");
% MTP and NCP do not call OpenSim, so they only need the MEX API.
usesOpenSim = dictionary("jmp", true, "gcp", true, "mtp", false, ...
    "ncp", false);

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
for name = options.Names
    args = {'-R2018a', ...
        ['COMPFLAGS=$COMPFLAGS ' standard ' /utf-8 /O2 /openmp /EHsc ' ...
            '/wd4996 /D_SILENCE_ALL_CXX17_DEPRECATION_WARNINGS'], ...
        '-outdir', mexFolder, ...
        '-output', char(outputName(outputs(name), options.Version, ...
            usesOpenSim(name))), ...
        fullfile(mexFolder, sources(name))};
    if usesOpenSim(name)
        args = [args cellfun(@char, openSimArgs, 'UniformOutput', false)];
    end
    if name == "ncp"
        % NCP calls MATLAB's BLAS for the same products MATLAB computes
        args = [args {'-lmwblas'}];
    end
    fprintf("Compiling %s\n", sources(name));
    mex(args{:});
end
end

% OpenSim MEX files carry the OpenSim version they were compiled against.
function name = outputName(base, version, usesOpenSim)
if usesOpenSim
    name = base + version;
else
    name = base;
end
end
