% This function is part of the NMSM Pipeline, see file for full license.
%
% This function computes path constraints (if any) for a gpops2 problem
%
% (struct) -> (struct)
%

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

function [constraint, constraints] = calcGpopsConstraint(constraints, ...
    constraintTermCalculations, allowedTypes, values, modeledValues, ...
    inputs)
constraint = [];
% Whether a term is allowed, and whether its calculation returns the
% updated term, are found once and kept on the term. The GPOPS functions
% keep their terms between calls, so later calls skip the ismember check
% and the try/catch. The allowed check is keyed by the allowed types so
% that terms never carry it between path and terminal constraints.
allowedKey = strjoin(string(allowedTypes), ",");
for i = 1:length(constraints)
    constraintTerm = constraints{i};
    if constraintTerm.isEnabled
        if ~isfield(constraintTerm, 'internalAllowedKey') || ...
                ~strcmp(constraintTerm.internalAllowedKey, allowedKey)
            constraintTerm.internalAllowedKey = allowedKey;
            constraintTerm.internalIsAllowed = isfield( ...
                constraintTermCalculations, constraintTerm.type) && ...
                any(ismember(allowedTypes, constraintTerm.type));
            constraints{i} = constraintTerm;
        end
        if constraintTerm.internalIsAllowed
            fn = constraintTermCalculations.(constraintTerm.type);
            if isfield(constraintTerm, 'internalReturnsTerm') && ...
                    ~constraintTerm.internalReturnsTerm
                newConstraint = fn(values, modeledValues, inputs, ...
                    constraintTerm);
            else
                try
                    [newConstraint, constraints{i}] = ...
                        fn(values, modeledValues, inputs, constraintTerm);
                catch
                    newConstraint = fn(values, modeledValues, inputs, ...
                        constraintTerm);
                    constraints{i}.internalReturnsTerm = false;
                end
            end
            constraint = cat(2, constraint, newConstraint);
        else
%             throw(MException('ConstraintTerms:IllegalTerm', ...
%                 strcat("Constraint term ",  constraintTerm.type, ...
%                 " is not allowed for this tool")))
        end
    end
end
end

