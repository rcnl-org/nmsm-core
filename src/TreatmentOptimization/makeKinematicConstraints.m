% This function is part of the NMSM Pipeline, see file for full license.
%
% This function reads the model's kinematic constraints so that treatment
% optimization can enforce them:
%   - Clamped coordinate ranges become limits on the position state bounds
%     (applied in makeOptimalControlBounds).
%   - Each enforced CoordinateCouplerConstraint becomes a polynomial that
%     sets the dependent coordinate from its independent coordinate in
%     every model evaluation (applyCoordinateCouplers), and the dependent
%     coordinate's generalized load is carried by the independent one
%     (foldCoupledLoads).
% The tracked joint angles and inverse dynamics loads (already resampled
% to the collocation points) and the initial guess angles and loads are
% made consistent with the couplers here, before the tracking splines are
% fit to them (makeStateDerivatives).
%
% (struct) -> (struct)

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

function inputs = makeKinematicConstraints(inputs)
inputs.coordinateCouplers = {};
if valueOrAlternate(inputs, 'enforceCoordinateCouplers', true)
    inputs.coordinateCouplers = makeCoordinateCouplers(inputs);
    inputs = applyCouplersToTrackedData(inputs);
end
inputs = findStatesCoordinateRanges(inputs);
if valueOrAlternate(inputs, 'enforceCoordinateRanges', true)
    warnOnRangeViolations(inputs, inputs.experimentalJointAngles, ...
        inputs.coordinateNames, "tracked");
    warnOnRangeViolations(inputs, inputs.initialJointAngles, ...
        inputs.initialCoordinateNames, "initial guess");
end
end

function couplers = makeCoordinateCouplers(inputs)
couplers = {};
osimCouplers = {};
constraintSet = inputs.model.getConstraintSet();
for i = 0 : constraintSet.getSize() - 1
    constraint = constraintSet.get(i);
    coupler = org.opensim.modeling.CoordinateCouplerConstraint ...
        .safeDownCast(constraint);
    if isempty(coupler)
        if constraint.get_isEnforced()
            warning("Treatment Optimization does not enforce the " + ...
                "%s %s in the model.", ...
                string(constraint.getConcreteClassName()), ...
                string(constraint.getName()))
        end
        continue
    end
    if coupler.get_isEnforced()
        couplers{end + 1} = makeCoordinateCoupler(inputs, coupler);
        osimCouplers{end + 1} = coupler;
    end
end
if isempty(couplers)
    return
end
checkDependentsAreNotStates(inputs, couplers);
checkDependentsAreNotTorqueControlled(inputs, couplers);
[couplers, order] = sortCoordinateCouplers(couplers);
osimCouplers = osimCouplers(order);
% Upstream couplers are applied to the angles first, so a coupler whose
% independent coordinate is itself coupled is fit over its coupled values
for i = 1 : length(couplers)
    upstream = {};
    for j = 1 : i - 1
        if couplers{j}.dependentCoordinate == ...
                couplers{i}.independentCoordinate
            upstream = couplers{j};
        end
    end
    couplers{i} = fitCoordinateCoupler(inputs, couplers{i}, ...
        osimCouplers{i}, upstream);
    inputs = applyCouplerToTrackedAngles(inputs, couplers{i});
end
end

function coupler = makeCoordinateCoupler(inputs, osimCoupler)
coupler.name = string(osimCoupler.getName());
independentNames = osimCoupler.getIndependentCoordinateNames();
if independentNames.getSize() ~= 1
    throw(MException("KinematicConstraints:MultipleIndependent", ...
        "Coordinate coupler " + coupler.name + " has more than " + ...
        "one independent coordinate, which Treatment Optimization " + ...
        "does not support. Set <enforce_coordinate_couplers> to " + ...
        "false to ignore the model's couplers."))
end
coupler.dependentCoordinate = ...
    string(osimCoupler.getDependentCoordinateName());
coupler.independentCoordinate = string(independentNames.get(0));
coupler.dependentIndex = findCoupledCoordinateIndex(inputs, ...
    coupler.dependentCoordinate, coupler.name);
coupler.independentIndex = findCoupledCoordinateIndex(inputs, ...
    coupler.independentCoordinate, coupler.name);
% OpenSim's moment arms about the independent coordinate (MuscleAnalysis,
% computeMomentArm) already include the coupled motion, and its moment
% arms about the dependent coordinate repeat them, so a surrogate model
% fit over both is inconsistent and its muscle moments would be counted
% twice
if any(string(valueOrAlternate(inputs, 'surrogateModelCoordinateNames', ...
        strings(0))) == coupler.dependentCoordinate)
    throw(MException("KinematicConstraints:DependentIsSurrogateCoordinate", ...
        "Coordinate " + coupler.dependentCoordinate + " is set " + ...
        "from " + coupler.independentCoordinate + " by the model's " + ...
        "coordinate coupler " + coupler.name + ", so it cannot be " + ...
        "in <surrogate_model_coordinate_list>: the muscle moment " + ...
        "arms about " + coupler.independentCoordinate + " already " + ...
        "include its motion. Remove it from the list, or set " + ...
        "<enforce_coordinate_couplers> to false."))
end

[coupler.dependentLoadIndex, coupler.independentLoadIndex] = ...
    findCoupledLoadIndices(coupler, ...
    erase(erase(string(inputs.inverseDynamicsMomentLabels), ...
    "_moment"), "_force"), "inverse dynamics loads");
end

% upstream is the coupler that sets this coupler's independent coordinate
% ({} if none). The coupled coordinate can then take any value upstream
% gives over its own fit domain, so the fit domain covers those too.
function coupler = fitCoordinateCoupler(inputs, coupler, osimCoupler, ...
    upstream)
scaleFactor = org.opensim.modeling.PropertyHelper.getValueDouble( ...
    osimCoupler.getPropertyByName('scale_factor'));
coupler.domain = findCouplerDomain(inputs, coupler);
if ~isempty(upstream)
    reach = evaluateCouplerFunction(upstream, linspace( ...
        upstream.domain(1), upstream.domain(2), 401)', 0);
    coupler.domain = [min(coupler.domain(1), min(reach)), ...
        max(coupler.domain(2), max(reach))];
end
[coefficients, coupler.center, coupler.width] = fitCouplerFunction( ...
    osimCoupler.getFunction(), coupler.domain, coupler.name);
% coefficients{k + 1} gives the k-th derivative with respect to the
% coordinate, in the normalized variable (q - center) / width
coupler.coefficients = {scaleFactor * coefficients};
for order = 1 : 3
    coupler.coefficients{order + 1} = ...
        polyder(coupler.coefficients{order}) / coupler.width;
end
end

% Sorts the couplers so each comes after the coupler that sets its
% independent coordinate. coupler.level is its place in a chain (0 if its
% independent coordinate is not coupled); couplers of one level keep the
% model's order. Positions are set in this order, and loads are folded
% from the highest level down (foldCoupledLoads).
function [couplers, order] = sortCoordinateCouplers(couplers)
dependents = cellfun(@(coupler) coupler.dependentIndex, couplers);
independents = cellfun(@(coupler) coupler.independentIndex, couplers);
names = string(cellfun(@(coupler) coupler.name, couplers, ...
    "UniformOutput", false));
upstream = zeros(size(couplers));
for i = 1 : length(couplers)
    setters = find(dependents == dependents(i));
    if length(setters) > 1
        throw(MException("KinematicConstraints:DuplicateDependent", ...
            "Coordinate " + couplers{i}.dependentCoordinate + " is " + ...
            "set by more than one of the model's coordinate " + ...
            "couplers (" + strjoin(names(setters), ", ") + "). " + ...
            "Keep only one, or set <enforce_coordinate_couplers> " + ...
            "to false."))
    end
    setter = find(dependents == independents(i), 1);
    if ~isempty(setter)
        upstream(i) = setter;
    end
end
levels = zeros(size(couplers));
for i = 1 : length(couplers)
    j = i;
    while upstream(j) > 0
        j = upstream(j);
        levels(i) = levels(i) + 1;
        if levels(i) >= length(couplers)
            throwCouplerCycle(names, upstream, j)
        end
    end
end
[~, order] = sort(levels);
couplers = couplers(order);
for i = 1 : length(couplers)
    couplers{i}.level = levels(order(i));
end
end

% Coupler j is in the cycle, found by following the upstream couplers.
function throwCouplerCycle(names, upstream, j)
cycle = names(j);
k = upstream(j);
while k ~= j
    cycle(end + 1) = names(k);
    k = upstream(k);
end
throw(MException("KinematicConstraints:CouplerCycle", ...
    "The model's coordinate couplers " + strjoin(flip(cycle), ", ") + ...
    " form a cycle, each setting the independent coordinate of " + ...
    "the next, which Treatment Optimization does not support. Set " + ...
    "<enforce_coordinate_couplers> to false to ignore the model's " + ...
    "couplers."))
end

% A coupled coordinate follows its independent coordinate at every
% evaluation, so it cannot also be optimized as a state. All of them are
% reported at once, with the coordinates that carry their motion.
function checkDependentsAreNotStates(inputs, couplers)
states = string(inputs.statesCoordinateNames);
dependents = string(cellfun(@(coupler) coupler.dependentCoordinate, ...
    couplers, "UniformOutput", false));
listed = find(ismember(dependents, states));
if isempty(listed)
    return
end
setBy = strings(size(listed));
for k = 1 : length(listed)
    coupler = couplers{listed(k)};
    setBy(k) = coupler.dependentCoordinate + " from " + ...
        coupler.independentCoordinate + " (" + coupler.name + ")";
end
independents = unique(string(cellfun(@(coupler) ...
    coupler.independentCoordinate, couplers(listed), ...
    "UniformOutput", false)), "stable");
if any(~ismember(independents, dependents))
    independents = independents(~ismember(independents, dependents));
end
missing = independents(~ismember(independents, states));
advice = "";
if ~isempty(missing)
    advice = " Add " + strjoin(missing, ", ") + " to the list.";
end
throw(MException("KinematicConstraints:DependentIsState", ...
    "<states_coordinate_list> includes " + strjoin(dependents(listed), ...
    ", ") + ", but the model's coordinate couplers set " + ...
    "them from other coordinates: " + strjoin(setBy, "; ") + ". A " + ...
    "coupled coordinate follows its independent coordinate at every " + ...
    "evaluation, so it cannot also be optimized. Remove " + ...
    strjoin(dependents(listed), ", ") + " from " + ...
    "<states_coordinate_list>; the coupled motion is optimized " + ...
    "through " + strjoin(independents, ", ") + "." + advice + ...
    " To ignore the model's couplers instead, set " + ...
    "<enforce_coordinate_couplers> to false."))
end

% A coupled coordinate's load is carried by its independent coordinate, so
% its folded tracked load is 0 and a torque control on it would have
% zero-width bounds (an initial guess of NaN, which GPOPS-II rejects with
% an unrelated interpolation error). All of them are reported at once.
function checkDependentsAreNotTorqueControlled(inputs, couplers)
torqueNames = string(valueOrAlternate(inputs, ...
    'torqueControllerCoordinateNames', strings(0)));
dependents = string(cellfun(@(coupler) coupler.dependentCoordinate, ...
    couplers, "UniformOutput", false));
listed = find(ismember(dependents, torqueNames));
if isempty(listed)
    return
end
carriedBy = strings(size(listed));
for k = 1 : length(listed)
    coupler = couplers{listed(k)};
    carriedBy(k) = coupler.dependentCoordinate + " by " + ...
        coupler.independentCoordinate + " (" + coupler.name + ")";
end
throw(MException("KinematicConstraints:DependentIsTorqueControlled", ...
    "The torque controller's <coordinate_list> includes " + ...
    strjoin(dependents(listed), ", ") + ", but the model's " + ...
    "coordinate couplers set them from other coordinates, so their " + ...
    "loads are carried by those coordinates: " + ...
    strjoin(carriedBy, "; ") + ". A torque control on a coupled " + ...
    "coordinate would have no load to match. Remove " + ...
    strjoin(dependents(listed), ", ") + " from the torque " + ...
    "controller's <coordinate_list>, or set " + ...
    "<enforce_coordinate_couplers> to false to ignore the model's " + ...
    "couplers."))
end

function index = findCoupledCoordinateIndex(inputs, coordinate, couplerName)
index = find(strcmp(inputs.coordinateNames, coordinate), 1);
if isempty(index)
    throw(MException("KinematicConstraints:CoordinateNotInData", ...
        "Coordinate " + coordinate + " of the model's coordinate " + ...
        "coupler " + couplerName + " is not in the IK data. " + ...
        "Include it, or set <enforce_coordinate_couplers> to false."))
end
end

function [dependentIndex, independentIndex] = findCoupledLoadIndices( ...
    coupler, names, listName)
dependentIndex = find(names == coupler.dependentCoordinate, 1);
independentIndex = find(names == coupler.independentCoordinate, 1);
if isempty(dependentIndex)
    dependentIndex = 0;
end
if isempty(independentIndex)
    independentIndex = 0;
end
if dependentIndex > 0 && independentIndex == 0
    warning("The %s include coupled coordinate %s but not %s, so " + ...
        "its load is not carried by %s.", listName, ...
        coupler.dependentCoordinate, coupler.independentCoordinate, ...
        coupler.independentCoordinate)
end
end

% The coupler function is fit over the positions the independent coordinate
% can reach: its tracked and initial guess data, widened as in
% makeOptimalControlBounds, and limited to the coordinate's clamped range.
function domain = findCouplerDomain(inputs, coupler)
data = inputs.experimentalJointAngles(:, coupler.independentIndex);
initialIndex = find(strcmp(inputs.initialCoordinateNames, ...
    coupler.independentCoordinate), 1);
if ~isempty(initialIndex)
    data = [data; inputs.initialJointAngles(:, initialIndex)];
end
padding = max([ ...
    max(valueOrAlternate(inputs, 'jointPositionsMultiple', 2)) * ...
    range(data), ...
    max(valueOrAlternate(inputs, 'jointPositionsMinRange', 0)), ...
    1e-2]);
domain = [min(data) - padding, max(data) + padding];
coordinate = inputs.model.getCoordinateSet().get( ...
    char(coupler.independentCoordinate));
if valueOrAlternate(inputs, 'enforceCoordinateRanges', true) && ...
        coordinate.get_clamped()
    domain = [max(domain(1), coordinate.getRangeMin()), ...
        min(domain(2), coordinate.getRangeMax())];
end
end

% Linear functions are copied exactly. Other functions are sampled and fit,
% in the normalized variable (q - center) / width, with the lowest degree
% polynomial (up to 9) that matches them to 1e-5 relative error. A
% polynomial is usable with CasADi and gives exact derivatives for the
% coupled velocities and accelerations.
function [coefficients, center, width] = fitCouplerFunction( ...
    osimFunction, domain, couplerName)
center = 0;
width = 1;
linearFunction = org.opensim.modeling.LinearFunction.safeDownCast( ...
    osimFunction);
if ~isempty(linearFunction)
    coefficients = [linearFunction.getSlope(), ...
        linearFunction.getIntercept()];
    return
end
x = linspace(domain(1), domain(2), 401)';
y = zeros(size(x));
argument = org.opensim.modeling.Vector(1, 0);
for i = 1 : length(x)
    argument.set(0, x(i));
    y(i) = osimFunction.calcValue(argument);
end
tolerance = 1e-5 * max(1, max(abs(y)));
for degree = 1 : 9
    [coefficients, ~, normalization] = polyfit(x, y, degree);
    center = normalization(1);
    width = normalization(2);
    fitError = max(abs(polyval(coefficients, (x - center) / width) - y));
    if fitError <= tolerance
        return
    end
end
warning("The function of coordinate coupler %s is approximated " + ...
    "by a degree 9 polynomial with a largest error of %g.", ...
    couplerName, fitError)
end

% Makes the tracked joint angles and inverse dynamics loads satisfy the
% couplers. OpenSim's inverse dynamics ignores constraints, so the tracked
% and initial guess loads are folded the same way as the modeled loads.
function inputs = applyCouplersToTrackedData(inputs)
for i = 1 : length(inputs.coordinateCouplers)
    inputs = applyCouplerToTrackedAngles(inputs, ...
        inputs.coordinateCouplers{i});
end
inputs.experimentalJointMoments = foldCoupledLoads( ...
    inputs.experimentalJointMoments, inputs.coordinateCouplers, ...
    inputs.experimentalJointAngles);
inputs = foldInitialJointMoments(inputs);
end

% The torque control initial guess comes from the initial loads, which are
% on the initial guess frames (without initial guess ID data, a copy of
% the tracked loads before resampling, like the initial angles). They are
% folded in their own label order with the coupled initial guess angles.
function inputs = foldInitialJointMoments(inputs)
if ~isfield(inputs, 'initialJointMoments') || ...
        isempty(inputs.initialJointMoments)
    return
end
labels = erase(erase(string(inputs.initialInverseDynamicsMomentLabels), ...
    "_moment"), "_force");
angleNames = string(inputs.initialCoordinateNames);
couplers = inputs.coordinateCouplers;
for i = 1 : length(couplers)
    [couplers{i}.dependentLoadIndex, couplers{i}.independentLoadIndex] = ...
        findCoupledLoadIndices(couplers{i}, labels, ...
        "initial guess inverse dynamics loads");
    couplers{i}.independentIndex = find(angleNames == ...
        couplers{i}.independentCoordinate, 1);
    if couplers{i}.dependentLoadIndex > 0 && ...
            (isempty(couplers{i}.independentIndex) || ...
            size(inputs.initialJointAngles, 1) ~= ...
            size(inputs.initialJointMoments, 1))
        warning("The initial guess loads of %s are not moved to %s, " + ...
            "because the initial guess angles do not include %s at " + ...
            "the same times.", couplers{i}.dependentCoordinate, ...
            couplers{i}.independentCoordinate, ...
            couplers{i}.independentCoordinate)
        couplers{i}.dependentLoadIndex = 0;
        couplers{i}.independentIndex = 1;
    end
end
inputs.initialJointMoments = foldCoupledLoads( ...
    inputs.initialJointMoments, couplers, inputs.initialJointAngles);
end

function inputs = applyCouplerToTrackedAngles(inputs, coupler)
inputs.experimentalJointAngles(:, coupler.dependentIndex) = ...
    evaluateCouplerFunction(coupler, ...
    inputs.experimentalJointAngles(:, coupler.independentIndex), 0);
dependentIndex = find(strcmp(inputs.initialCoordinateNames, ...
    coupler.dependentCoordinate), 1);
independentIndex = find(strcmp(inputs.initialCoordinateNames, ...
    coupler.independentCoordinate), 1);
if ~isempty(dependentIndex) && ~isempty(independentIndex)
    inputs.initialJointAngles(:, dependentIndex) = ...
        evaluateCouplerFunction(coupler, ...
        inputs.initialJointAngles(:, independentIndex), 0);
end
end

function inputs = findStatesCoordinateRanges(inputs)
numStates = length(inputs.statesCoordinateNames);
inputs.statesCoordinateRangeMin = -inf(1, numStates);
inputs.statesCoordinateRangeMax = inf(1, numStates);
if ~valueOrAlternate(inputs, 'enforceCoordinateRanges', true)
    return
end
coordinateSet = inputs.model.getCoordinateSet();
for i = 1 : numStates
    name = char(inputs.statesCoordinateNames(i));
    if coordinateSet.contains(name) && coordinateSet.get(name).get_clamped()
        inputs.statesCoordinateRangeMin(i) = ...
            coordinateSet.get(name).getRangeMin();
        inputs.statesCoordinateRangeMax(i) = ...
            coordinateSet.get(name).getRangeMax();
    end
end
end

function warnOnRangeViolations(inputs, jointAngles, coordinateNames, ...
    dataName)
coordinateSet = inputs.model.getCoordinateSet();
for i = 1 : length(coordinateNames)
    name = char(coordinateNames(i));
    if ~coordinateSet.contains(name) || ...
            ~coordinateSet.get(name).get_clamped()
        continue
    end
    rangeMin = coordinateSet.get(name).getRangeMin();
    rangeMax = coordinateSet.get(name).getRangeMax();
    violation = max([rangeMin - min(jointAngles(:, i)), ...
        max(jointAngles(:, i)) - rangeMax]);
    if violation > 1e-6
        if any(strcmp(inputs.statesCoordinateNames, name))
            consequence = "The optimized motion is held inside the range.";
        else
            consequence = "It is not a state, so it is not changed.";
        end
        warning("The %s data of %s leave its clamped range " + ...
            "[%g, %g] by up to %g. %s", dataName, name, rangeMin, ...
            rangeMax, violation, consequence)
    end
end
end
