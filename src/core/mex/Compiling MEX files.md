## Compiling MEX files

New versions of MEX files may need to be compiled with new OpenSim API versions. These directions apply to compiling new MEX files for Windows only and adding them for use in the NMSM Pipeline. 

1. Install [Visual Studio Community or Build Tools for Visual Studio](https://visualstudio.microsoft.com/vs/older-downloads/). 
   The version of Visual Studio should match your MATLAB version. Check compatibility at: https://www.mathworks.com/support/requirements/previous-releases.html
   Click your MATLAB release, then "Supported Compilers". For example, R2024b supports Microsoft Visual C++ 2022.

2. While installing Visual Studio, download the Desktop development with C++, which includes Windows SDK, MSVC v143 build tools, and C++ core features.

3. Make sure Matlab is configured to use the correct compiler by running `mex -setup C++` in the Command Window. If the configured version is not 'Microsoft Visual C++ XXXX'(the version you installed), use one of the options given to choose the correct compiler. 

4. Inside the scripts `compileInverseDynamicsMex.m` and `compilePointKinematicsMex.m` in the `nmsm-core\src\core\mex` directory, replace the references to the OpenSim installation directory with the directory on your computer for the OpenSim version you are compiling for. Keep the internal structure (such as `sdk\lib`) the same, only changing the start of the paths.
   If compilation fails, possible reasons include OpenSim requiring a newer C++ standard or changes to the SDK folder structure. Check the compiler flags and library paths in the script.

5. Change the include statement linking the Windows SDK `ucrt` directory to match your local Windows SDK installation. The only difference between your path and the one in the script is likely a version number. 

6. Run the compilation script. If everything was linked correctly, you will see `Building with 'Microsoft Visual C++ XXXX'(the version you installed). MEX completed successfully.` for each script. 

These steps will compile new MEX files. To add them to the NMSM Pipeline:

1. You will need the OpenSim API version number in a number format. Assuming the API version linked to Matlab is the same as the one you just compiled, run getOpenSimVersion() in the Command Window to get this number. As an example, running this function on OpenSim 4.7 should return `40700`.

2. Rename the compiled inverse dynamics and point kinematics MEX functions to `inverseDynamicsWithExtraCalcsMexWindowsXXXXX.mexw64` and `pointKinematicsMexWindowsXXXXX.mexw64` respectively. The `XXXXX` should be replaced with the version number from the previous step. 

3. Open `inverseDynamics.m` and `pointKinematics.m`. These files have a similar structure, each with a portion inside an `if isequal(mexext, 'mexw64')` statement. 

4. In each file, copy the first if statement inside the `mexw64` case and paste a copy above it. As an example, if 4.5.1 is the most recent MEX version, you would copy this:

```
    if version >= 40501
        [inverseDynamicsMoments, angularMomentum, metabolicCost, ...
            massCenterVelocity] = ...
            inverseDynamicsWithExtraCalcsMexWindows40501(time, ...
            jointAngles, jointVelocities, jointAccelerations, ...
            coordinateLabels, appliedLoads, muscleActivations, ...
            computeAngularMomentum, computeMetabolicCost);
```

5. Change the original if statement below your copy to an elseif statement. 

6. Change the version number in your copied if statement at the top of the block to your current version number from the first step, and change the function call inside this if statment to use your new MEX file. 

The NMSM Pipeline will now be able to use your new MEX functions when needed.

## Compiling the Ground Contact Personalization point kinematics MEX

Ground Contact Personalization (GCP) computes foot marker and spring marker kinematics with `pointKinematicsByBodySingleThreadMexWindowsXXXXX.mexw64`. It is `PointKinematicsByBody.cpp` built with `-DNTHREADS=1`: it reads each body's transform and velocity once per time point and computes every point on that body from them, and it runs one thread with one copy of the model, because GCP's parallel workers (finite-difference gradients in `lsqnonlin`) already use every core. It replaces `pointKinematicsSingleThreadMexWindows40600.mexw64` (`PointKinematicsSingleThread.cpp`, the multi-point MEX with `NTHREADS` 1), which GCP no longer uses.

To compile it for one OpenSim version, follow steps 1–3 above to set up the compiler. Then run, for example:

```matlab
compileGcpPointKinematicsMex("C:\OpenSim 4.6", 40600)
```

The second argument is the version number from `getOpenSimVersion()`, used in the file name. If your Windows SDK version differs from `10.0.22621.0`, pass it as the third argument.

To use a new version, open `prepareGroundContactPersonalizationInputs.m` and add it to the version checks in the `copyMexFunction` subfunction. OpenSim versions without this MEX function use `pointKinematicsMexWindowsXXXXX.mexw64`, which has the same interface.

## Compiling the Treatment Optimization MEX functions

Treatment Optimization uses two faster MEX functions where they are built:

- `InverseDynamicsModeledValues.cpp` → `inverseDynamicsModeledValuesMexWindowsXXXXX.mexw64`. This is inverse dynamics with the same arguments and outputs as `inverseDynamicsBasedModeledValuesMexWindows.cpp`.
- `PointKinematicsByBody.cpp` → `pointKinematicsByBodyMexWindowsXXXXX.mexw64`. This is point kinematics with the same interface as `PointKinematics.cpp`.

Both resolve coordinate names once per call (shared code in `MexCoordinateIndices.h`) and write the state by index. Point kinematics reads each body's transform and velocity once per time point and computes every point on that body from them.

To compile both for one OpenSim version, follow steps 1–3 above to set up the compiler. Then run, for example:

```matlab
compileTreatmentOptimizationMex("C:\OpenSim 4.5", 40500)
compileTreatmentOptimizationMex("C:\OpenSim 4.6", 40600)
```

The first argument is the OpenSim installation folder (with its `sdk` folder), and the second is the version number from `getOpenSimVersion()`. An optional third argument gives the Windows SDK version, which defaults to `10.0.22621.0`.

`hasTreatmentOptimizationMex.m` lists the versions these builds exist for (currently 4.5.0 and 4.6 or later). When you add a build for another version, update it along with the version checks in `pointKinematics.m`, `inverseDynamics.m`, and `initializeMexOrMatlabParallelFunctions.m`. Other versions keep using the older MEX functions.