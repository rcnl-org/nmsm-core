// This file is part of the NMSM Pipeline, see file for full license.
//
// Helpers shared by the Treatment Optimization MEX functions. Coordinate
// names are resolved to state Q and U indices once per call, in the main
// thread, so that the OpenMP loops write the state directly by index and
// never call the MATLAB API (which is not thread safe).

// ----------------------------------------------------------------------- //
// The NMSM Pipeline is a toolkit for model personalization and treatment  //
// optimization of neuromusculoskeletal models through OpenSim. See        //
// nmsm.rice.edu and the NOTICE file for more information. The             //
// NMSM Pipeline is developed at Rice University and supported by the US   //
// National Institutes of Health (R01 EB030520).                           //
//                                                                         //
// Copyright (c) 2026 Rice University and the Authors                      //
// Author(s): Robert Salati                                                //
//                                                                         //
// Licensed under the Apache License, Version 2.0 (the "License");         //
// you may not use this file except in compliance with the License.        //
// You may obtain a copy of the License at                                 //
// http://www.apache.org/licenses/LICENSE-2.0.                             //
//                                                                         //
// Unless required by applicable law or agreed to in writing, software     //
// distributed under the License is distributed on an "AS IS" BASIS,       //
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or         //
// implied. See the License for the specific language governing            //
// permissions and limitations under the License.                          //
// ----------------------------------------------------------------------- //

#ifndef NMSM_MEX_COORDINATE_INDICES_H
#define NMSM_MEX_COORDINATE_INDICES_H

#include "mex.h"
#include <OpenSim/OpenSim.h>
#include <string>
#include <vector>

struct CoordinateIndices {
    std::vector<int> qIndex;   // index into State Q for each label
    std::vector<int> uIndex;   // index into State U for each label
    std::vector<bool> locked;  // default locked flag for each label
};

// Reads the cell array of coordinate names and finds each coordinate's Q
// and U index in the state. Requires the state to be realized to Model.
// Mobilizers in OpenSim models built from CustomJoints and PinJoints have
// as many Qs as Us, which is checked when the model is loaded.
inline CoordinateIndices resolveCoordinateIndices(const mxArray* labels,
        const OpenSim::Model& model, const SimTK::State& state) {
    CoordinateIndices indices;
    const mwSize numLabels = mxGetNumberOfElements(labels);
    const SimTK::SimbodyMatterSubsystem& matter = model.getMatterSubsystem();
    for (mwSize k = 0; k < numLabels; k++) {
        const mxArray* cell = mxGetCell(labels, k);
        char* name = mxArrayToString(cell);
        if (name == nullptr) {
            mexErrMsgTxt("Coordinate labels must be a cell array of char.");
        }
        std::string label(name);
        mxFree(name);
        if (!model.getCoordinateSet().contains(label)) {
            mexErrMsgTxt(("The model has no coordinate named " + label)
                .c_str());
        }
        const OpenSim::Coordinate& coordinate =
            model.getCoordinateSet().get(label);
        const SimTK::MobilizedBody& body =
            matter.getMobilizedBody(coordinate.getBodyIndex());
        const int mobilizerIndex = coordinate.getMobilizerQIndex();
        indices.qIndex.push_back(body.getFirstQIndex(state) + mobilizerIndex);
        indices.uIndex.push_back(body.getFirstUIndex(state) + mobilizerIndex);
        indices.locked.push_back(coordinate.get_locked());
    }
    return indices;
}

// Column-major access to a MATLAB double matrix
inline double matrixValue(const double* data, mwSize rows, mwSize row,
        mwSize column) {
    return data[row + rows * column];
}

#endif
