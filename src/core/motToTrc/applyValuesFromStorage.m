% This function iterates through the storage and applies the coordinate
% values in order.
%
% Each column's coordinate and values (converted from degrees for
% rotational coordinates if the storage is in degrees) are found once.
% The model state is then set and assembled after each coordinate of each
% row, as before.

% Copyright RCNL *change later*

% (Model, State, Storage, TimeSeriesTableVec3, number) -> None
function applyValuesFromStorage(model, state, storage, table, params)
import org.opensim.modeling.*
inDegrees = storage.isInDegrees();
numColumns = storage.getColumnLabels().size() - 1;
coordinates = cell(1, numColumns);
values = cell(1, numColumns);
for j = 1:numColumns
    [coordinates{j}, values{j}] = getColumnCoordinateAndValues(model, ...
        storage, j, inDegrees);
end
for i=0:storage.getSize()-1
    for j=1:numColumns
        coordinates{j}.setValue(state, values{j}(i + 1));
        model.assemble(state);
    end
    model.assemble(state);
    table.appendRow(i/params.dataRate, ...
    recordMarkersFromState(model, state));
end
end

% (Model, Storage, number, logical) -> (Coordinate, Array of double)
% Returns the coordinate named by a storage column label and the values
% of that column to set it to.
function [coordinate, values] = getColumnCoordinateAndValues(model, ...
    storage, column, inDegrees)
import org.opensim.modeling.*
dbl = ArrayDouble();
storage.getDataColumn(column-1, dbl);
coordinate = getCoordinateFromName(model, ...
    storage.getColumnLabels.get(column));
values = zeros(1, storage.getSize());
for row = 1:storage.getSize()
    values(row) = dbl.get(row - 1);
end
if inDegrees
    if coordinate.getMotionType().toString().toCharArray()' == ...
            "Rotational"
        values = deg2rad(values);
    end
end
end
