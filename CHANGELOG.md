# Changelog

## v1.5.5 2026-xx-xx

### Added
- Added an MTP cost term called "grouped_activation_similarity" that penalizes magnitude and shape differences between modeled muscle activations within each <activation_muscle_groups> entry.
- Added support for OpenSim 4.6.
- Treatment Optimization now enforces the model's kinematic constraints: clamped coordinate ranges limit the position bounds of state coordinates, and CoordinateCouplerConstraints set each coupled coordinate from its independent coordinate, whose inverse dynamics loads then include the coupled coordinate's. Both are on by default and can be turned off with <enforce_coordinate_ranges> and <enforce_coordinate_couplers>; a coupled coordinate in <states_coordinate_list>, <surrogate_model_coordinate_list> or a torque controller's <coordinate_list> is now an error.

### Fixed
- Fixed a bug causing JMP to ignore the final frame in a time range.
- Fixed a bug causing the MTP grouped_normalized_muscle_fiber_length cost term to crash when the first <normalized_fiber_length_muscle_groups> entry has one muscle and a later entry has more than one.
- Added clear error messages for settings files where every JMP or MTP task or every GCP contact surface is disabled, where MTP, NCP, GCP or Treatment Optimization has no results_directory (now required by every tool except JMP), where a coordinate_list or states_coordinate_list entry is not in the model or IK data, where an MTP EMG channel group is not in the EMG data, and where MTLI is given an unknown cost term.
- Fixed a bug allowing a GCP ground reaction column missing from the GRF file to be parsed as NaN forces.
- Fixed a bug causing NCP to crash when its settings file name is given as a character array.
- Fixed a bug causing MTP and MTLI muscle group terms to compare the wrong muscles when a group list left out the first modeled muscle or the modeled muscles were not a continuous block of the model. A muscle in one of these groups that is not being modeled is now an error.
- Fixed a bug causing the MTP minimum and maximum normalized fiber length cost terms to penalize a muscle's whole fiber length past the limit instead of only the amount past it.
- Fixed a bug causing GCP to assign the wrong values to every design variable after the resting spring length when a task optimizes the resting spring length.
- Fixed a bug causing the GCP force plate rotation design variable to have no effect.
- Fixed a bug causing GCP tasks that do not optimize the electrical center shift or force plate rotation to ignore the values found by earlier tasks.
- Fixed a bug causing GCP to crash when the neighbor_spring_constant cost term is used without a ground reaction moment cost term, or when the last task has no ground reaction moment cost term.
- Fixed a bug causing synergy-driven Treatment Optimization to read muscle parameters (pennation angle, and any optimal fiber length, tendon slack length or max isometric force not in the osimx) from the wrong muscle when the modeled muscles are not the model's first muscles in order.
- Fixed a bug causing the Design Optimization angular_momentum_minimization cost term to crash whenever enabled.
- Fixed a bug preventing the built-in Design Optimization model functions (applyBeltSpeedParameter, applyMaxIsometricForceParameter, applyOptimalFiberLengthParameter, applyTendonSlackLengthParameter) from being used.
- Fixed a bug causing Design Optimization user-defined parameters of the same type to overwrite each other.
- Fixed a bug causing absolute metabolic cost goals to never compute the metabolic cost.
- Fixed a bug causing synergy_vector_symmetry to compare the wrong weights when synergy groups have different numbers of muscles.
- Fixed a bug causing data preprocessing to put muscle analysis files in the wrong trial folders when there are more than 9 trials.
- Fixed a bug causing MTP and NCP to read _FiberLength.sto instead of _Length.sto.
- Fixed a bug causing MTLI to fail when passive inverse dynamics columns end in _force.
- Fixed a bug causing Treatment Optimization to save tracked positions, velocities and accelerations with the wrong time.
- Fixed a bug causing NCP activation_tracking to compare the wrong muscles when the MTP results list muscles in a different order.
- Fixed a bug causing NCP to copy MTLI muscle parameters to the wrong muscles when the synergy groups do not list muscles in model order.
- Fixed a bug causing NCP to crash, or grouped_activations and grouped_fiber_lengths to use the wrong muscles, in some cases such as running NCP on the left leg only.
- Added an error when a synergy name such as RightLeg_7 refers to a synergy that its group does not have.
- Added an error when enforce_bilateral_symmetry is used with synergy groups that list mirrored muscles in different orders.
- Added an error for an invalid <surrogate_model_polynomial_degree>.
- Added an error when the MTLI passive_joint_moment cost term is used with passive trials that do not have 101 time points.
- Fixed a bug causing the JMP marker error report to crash on OpenSim 4.5.2 and later.
- Fixed a bug causing GCP to crash when nmsm-core is installed in a folder whose name does not contain nmsm-core.

### Changed
- Surrogate model creation is faster and no longer uses eval.
- On OpenSim 4.6, GCP uses a single-thread point kinematics MEX file, so the parallel workers no longer compete for cores.

## v.1.5.4 2026-09-12

### Added
- Added an electromechanical delay deviations term to MTP called "electromechanical_delay"
- Changed MTP saving function to save activation time constants and electromechanical delays in units of seconds instead of the units that the optimizer used.
- Added new NCP cost terms muscle_activation_minimization and synergy_activation_minimization
- Added a progress bar to NCP, and now allow graceful premature canceling of NCP optimizations

### Fixed
- Fixed bug causing incorrect files to be parsed based on their prefix
- Fixed bug causing muscle-tendon lengths and velocities to not be parsed correctly

## Changed
- Made significant speed ups to NCP


## v.1.5.3 - 2026-02-27

### Fixed
- Fixed bug causing old Treatment Optimization Results to not plot with new versions.
- Correctly display pipeline version in osimx files.

## v.1.5.2 - 2026-01-26

### Added
- The OpenSim GUI can now load and save relative file paths.

### Fixed
- The OpenSim GUI now correctly loads cost terms using the "synergy_list" tag
- Treatment Optimization tracking cost terms and deviation constraint terms track appropriate reference data when allowing the duration of the motion to change
- Joint Model Personalization is supported on newer builds of the OpenSim API, adding support for Apple silicon processors such as M1 and newer models


## v.1.5.1 - 2026-01-20

### Added
- Treatment Optimization now outputs new files in a "Analysis" folder.
- plotTreatmentOptimizationResultsFromSettingsFile plots joint accelerations now.

### Fixed
- The OpenSim GUI no longer labels constraint terms as using "synergy_group"
- The OpenSim GUI now correctly parses cost and constraint terms with the "synergy" component type.


## v.1.5.0 - 2026-01-06

### Added
- All tools now check whether the project file is opened and throw a useful error message if it is not opened.
- The project file now has a startup script that checks the installation status of GPOPS-II and OpenSim.
- Created `plotJmpResultsFromSettingsFile()` to be in line with plotting functions for other tools.
- Muscle-Tendon Personalization now saves total, passive, and active muscle forces, along with tendon forces.
- `plotMtpResultsFromSettingsFile()` now plots total, passive, and active muscle forces.
- Treatment Optimization plotting functions have optional arguments `columnsToUse`, `columnNames`, `legend`, `displayRmse`, and `figureGridSize`.
- `plotTreatmentOptimizationJointAngles()` and `plotTreatmentOptimizationJointVelocities()` have optional argument `useRadians`.
- Treatment Optimization has new cost and constraint terms for `synergy_vector_symmetry`.
- Treatment Optimization has an additional new cost term: `generalized_speed_minimization`.
- Function arguments have autocomplete for main tool functions and plotting functions.
- Main body MTP added cost terms for minimum and maximum normalized fiber length values.
- plotNcpResultsFromSettingsFile() allows an optional argument for a different results directory than the one in the settings file.

### Fixed
- `plotJmpResultsFromSettingsFile()` now checks for markers in the settings file that are not in the marker file.
- Joint Model Personalization GUI now correctly has orientation bounds in radians instead of degrees.
- Fixed a bug that could prevent Ground Contact Personalization from starting on Windows
- MTP plotting now displays electromechanical delay in units of seconds.

### Changed
- `getPlottingParams()` sets the default plot color to `"default"` for compatibility with Matlab 2025a dark mode.
- The `muscle_activation_minimization` cost term in Treatment Optimization allows users to specify the exponent to raise activations to minimize to using `<exponent>`. Default is 2.
- GCP output file names now specify gcp_modeled for quantities as modeled by GCP, and gcp_adjusted for experimental forceplate quantities adjusted by GCP.
- Changed active force length and force velocity curve parameters to be consistent with OpenSim.


## v.1.4.3 - 2025-07-14

### Added
- The Joint Model Personalization GUI tool now allows for selection of markers to be used in a task.
- The Treatment Optimization GUIs now allow for the trial prefix to be specified in the tool.
- The `muscle_activation_tracking` cost term supports a `<scale_factor>` to track scaled versions of previous muscle activations.
- New Treatment Optimization cost term `synergy_vector_symmetry` keeps two synergy vectors weights' similar.
- New Treatment Optimization constraint terms: `muscle_activation_deviation`, `muscle_activation_value`, `controller_deviation`, `controller_value`
- The Treatment Optimization `<synergy_normalization_method>` can be set to `none` to retain input synergy magnitudes.


### Fixed
- Bugs related to parsing EMG column names from files with inconsistent ordering have been fixed for Muscle Tendon Personalization.


### Changed
- Metabolic cost calculation has been revised for consistency with previously published research.


## v1.4.2 - 2025-06-06

### Fixed
- Treatment Optimization tools correctly load previous results with different state and control column name orders.
- `IntegratedQuantitiesPreviewTool()` correctly displays impulses for multiple contact surfaces alongside metabolic cost.


### Changed
- 'plotTreatmentOptimizationSynergyControls()' splits synergy weights plots by synergy set for readability. This function now requires an osimx file input to parse the synergy set from.
- 'plotNcpResultsFromSettingsFile()' and 'plotTreatmentOptimizationResultsFromSettingsFile()' have been updated to support the new 'plotTreatmentOptimizationSynergyControls()' change.


## v1.4.1 - 2025-05-30

### Added
- Treatment Optimization joint positions and velocities may be plotted in degrees or radians (`useRadians=0` for degrees, `1` for radians).
- `IntegratedQuantitiesPreviewTool()` can read a Design Optimization settings file and display initial values for integrated quantities (metabolic cost, propulsive/braking impulse) that are otherwise difficult to estimate.


### Fixed
- States are reordered when parsing initial values to account for initial/tracked quantities having a different order from the current states.


### Changed
- The `<surrogate_model_coordinate_list>` to choose which coordinates to include in muscle model fitting can include non-state coordinates.
- Treatment Optimization plotting functions plot synergy weights when relevant.
- `plotNcpResultsFromSettingsFile()` plots synergy controls.
- The GUI recognizes cost and constraint term fields `<axes>` and `<sequence>`.
- The GUI recognizes synergy-driven Treatment Optimization fields `<load_surrogate_model>`, `<save_surrogate_model>`, `<synergy_vector_normalization_method>`, and `<synergy_vector_normalization_value>`.


## v1.4.0 - 2025-04-24

### Added
- This release includes the first version of the NMSM Pipeline GUI for OpenSim. This allows users to create settings files compatible with all tools through the OpenSim GUI
	- Steps for installing the GUI are included in the `How to Install.pdf` document
- For GUI compatibility, Treatment Optimization cost and constraint terms using various components can now be formed on lists of components
	- Example: two coordinate tracking terms with `<coordinate>` elements can be combined into a single term with a space-separated `<coordinate_list>`
- Ground Contact Personalization (GCP) supports force plate rotation adjustment alongside the existing force plate electrical center location adjustment
- Many new cost and constraint terms have been added to Treatment Optimization tools
	- These include constraint forms of previously existing cost terms as well as terms based on new quantities such as body orientation and center of pressure
	- For the full list, review the documents `Cost Terms.pdf` and `Constraint Terms.pdf` included with this release
- Terms like marker or body orientation tracking that depend on axes now take an `<axes>` element where users specify some combination of X, Y, and Z
- Cost and constraint terms using external loads (including center of pressure) support a `<time_ranges>` element to limit the range of a term's application
	- Times are given as normalized time ranges, such as `<time_ranges>0.2 0.6</time_ranges>`, which would only apply a cost or constraint from 20% to 60% of a motion
	- This may be useful in cases such as constraining a vertical force to be close to zero only when a foot is required to be out of contact
	- Multiple time ranges may be used on a single term by giving multiple time pairs (Example: `<time_ranges>0 0.2 0.6 1</time_ranges>` to apply a term in the opposite of the above example range)
- Design Optimization (DO) supports user-defined constraint terms, with similar functionality available to user-defined cost terms
	- User-defined constraint terms have the signature `function constraintValue = function_name(values, modeledValues, inputs, costTerm)`
	- User-defined constraints can be either `path` or `terminal`, similar to how user-defined cost functions are `continuous` or `discrete`
- GCP and Treatment Optimiation save copies of optimized ground reactions in a center of pressure format for easy visualization in the OpenSim GUI


### Fixed
- Optimized ground reactions from GCP are saved with the column order expected by the OpenSim GUI
- .osimx files created by Model Personalization tools are printed with correct indentation for readability
- JMP safely handles absolute file paths given in the `<output_model_file>` element
- plotTreatmentOptimizationJointVelocities properly normalizes splined data points


### Changed
- On Windows machines, GCP is five to ten times faster by using precompiled functions for point kinematics analyses
- GCP handles motions that lift contact elements high above the ground more accurately with vertical force curve adjustments
- Treatment Optimization is significantly faster due to more efficent point kinematics analyses and improved indexing of modeled data
	- Speed is particularly improved for models with external loads


## v1.3.2 - 2024-10-28

### Added
- Treatment Optimization plotting function `plotTreatmentOptimizationResultsFromSettingsFile()` can optionally take an override results directory as a second argument to plot results from a directory other than the one in the given settings file


### Fixed
- Neural Control Personalization plots requiring multiple plot windows will correctly format overflow windows to match the first
- Prescribed coordinates in Design Optimization are saved to results correctly for free final time problems


### Changed
- Updated calls to the MATLAB `size()` function to prevent compatibility warning messages on MATLAB R2024a and newer


## v1.3.1 - 2024-10-01

### Added
- Marker tracking in Treatment Optimization (TO) can be used to track a subset of directions in the ground frame (default x, y, and z directions)
	- To change the included subset, add `<axes>true true true</axes>` with the first, second, or third entry set to `false` for an excluded direction
- TO synergy vectors can be used and saved normalized by either sum or magnitude of a given value (default sum to 1)
	- Inside the `<RCNLSynergyController>`, add `<synergy_vector_normalization_method>` set to `sum` or `magnitude` and add `<synergy_vector_normalization_value>` set to the desired vector sum or magnitude
- The root directory now includes installation instructions for the pipeline (`How to Install.pdf`)


### Fixed
- TO runs using point kinematics will no longer crash with OpenSim 4.5.1 linked to MATLAB
- TO marker tracking will track multiple markers correctly at the same time


### Changed
- Optimizing synergy vectors during TO is significantly faster
- TO plotting functions will automatically convert rotational input quantities from degrees when comparing to radians


## v1.3.0 - 2024-09-23

### Added
- Joint Model Personalization can scale point constraints with bodies
- Individual Muscle-Tendon Personalization (MTP) design variables can be included or excluded
- MTP supports a series of `<MTPTask>`s, setting up multiple-stage optimizations with individual sets of design variables and cost terms
- Plotting function `plotMtpHillTypeMuscleParamsCompare()` can compare sets of muscle parameters optimized by MTP
- Ground Contact Personalization (GCP) can optimize a change in experimental electrical center values to correct for force plate errors and produce ground reaction moments more consistent with physical models
	- Individual electrical center shift dimensions can be added as design variables `<electricalCenterX>`, `<electricalCenterY>`, and `<electricalCenterZ>`
	- Electrical center adjustment can be regularized with the `electrical_center_shift` cost term
	- An updated version of the experimental ground reactions file will be saved with the new electrical center
- GCP saves updated full-body kinematics and modeled ground reactions with modified foot motion if all `<GCPContactSurface>`s have the same time range
- GCP kinematic periodicity relative to experimental motion can be enforced with the new `kinematic_periodicity` cost term
- Model personalization plot windows have titles indicating the data displayed
- Treatment Optimization (TO) now uses a `tracked_quantities_directory` for experimental data or data to track and an `initial_guess_directory` for initial values
	- Missing intial guess values will be copied from tracked quantities, and missing quantities to track will be copied from initial guess data if available
- TO states and controls can optionally have minimum search bounds set in addition to search scale factors
	- Fields ending in `scale_factor` have an equivalent `minimum_range`
- TO cost calculations can be normalized within individual cost term types instead of by the total number of cost terms by setting the optional `<normalize_cost_by_term_type>` to true
- New TO cost terms:
	- Controller shape tracking
	- Controller minimization
	- Scaled controller tracking
		- Adding a `<scale_factor>` to a `controller_tracking` cost term will track a scaled version of the reference control
- User-defined TO model functions can be used to modify either an element of the OpenSim model or part of the states or controls
	- This allows users to create their own rules for modifying states or controls with custom parameters or feedback mechanisms before model dynamics are calculated
- TO joint velocities can be plotted with the `plotTreatmentOptimizationJointVelocities()` function
- New plotting functions for all tools will plot relevant results from settings files when run in the same directory as the settings file. Functions include:
	- `plotJmpResultsFromSettingsFile()`
	- `plotMtpResultsFromSettingsFile()`
	- `plotNcpResultsFromSettingsFile()`
	- `plotGcpResultsFromSettingsFile()`
	- `plotTreatmentOptimizationResultsFromSettingsFile()`
- Using the OpenSim 4.5.1 API linked with MATLAB is now supported


### Fixed
- MTP plots can properly display absolute length adjustments from Muscle-Tendon Length Initialization
- GCP updates tracked experimental ground reaction moments to use the modified spring resting length for consistency


### Changed
- GCP rotation tracking allowable error should now be given in radians to be consistent with TO cost terms
- Plot visuals have been improved and made more consistent between tools with new MATLAB grid features
- TO computes metabolic cost with a MATLAB implementation of a Bhargava metabolic cost model


## v1.2.0 - 2024-05-09

### Added
- MTP can now use translational coordinates spanned by muscles.
- Added a plotting function to show the distribution of spring stiffnesses in GCP.


### Fixed
- Fixed a bug where Treatment Optimization tracking terms were using the wrong time array
- MTP now properly saves passive model moments when input passive moment data has multiple columns with non-zero data.
- Fixed a bug with plotting JMP results where the marker names ordering was not respected.
- Fixed a bug with GCP damping terms not being applied correctly.
- Fixed a bug where the wrong muscle tendon length file was parsed in Treatment Optimization.
- Fixed a bug with the incorrect time array being used for the initial guess and dependency finding steps of Treatment Optimization.


### Changed
- Treatment Optimization now no longer splines results back to the initial time points, instead using the collocation time points as the final results. This reduces numerical inconsistencies between the tracking and verification steps.
- Some Treatment Optimization plotting functions have been improved.
- The surrogate model has been sped up.
- The surrogate model now uses an independent data directory. A script has been added (`src/SurrogateModelCreation/surrogateKinematicsScript.m`) to generate Latin hypercube sample (LHS) kinematics for the surrogate model. This improves accuracy when finding novel motion.
- .sto file parsing has been sped up.
- Improved the quality of the Treatment Optimization initial guess.
- Changed the way Treatment Optimization results are saved to make VO easier.


## v1.1.0 - 2024-03-10

### Added
- Joint Model Personalization (JMP) tasks can contain a `<marker_list>` explicitly naming markers to track
- Plotting functions for Muscle Tendon Personalization (MTP)
- Plotting function for overall variability accounted for (VAF) and activation RMS error for Neural Control Personalization (NCP)
- Treatment Optimization can use both torque and synergy controllers, as well as both types in the same Model
- Treatment Optimization can modify a subset of model coordinates, taking prescribed values from input data for others
- Synergy-driven Treatment Optimization can optionally adjust synergy vectors
- Synergy-driven Treatment Optimization tools automatically create surrogate polynomial muscle models instead of requiring a separate tool
- Design Optimization can solve open/free final time problems
- New Treatment Optimization cost terms:
	- Marker position tracking
	- Joint power minimization
	- Joint energy generation goal
	- Joint energy absorption goal
	- Propulsive impulse goal
	- Braking impulse goal
	- Muscle activation minimization
	- External torque control minimization
	- Whole body angular momentum minimization
	- Relative walking speed goal
	- Relative metabolic cost per time
	- Relative metabolic cost per distance traveled
- New Treatment Optimization constraint terms:
	- Initial state position
	- Limit muscle activation
	- Limit normalized fiber Length
	- Synergy weight sum
- Plotting functions for Treatment Optimization results


### Fixed
- JMP preserves all joint parameters through multiple tasks
- Muscle-Tendon Length Initialization tracks passive data with extra muscle analysis files present
- NCP accurately tracks joint moments with multiple synergy groups


### Changed
- Ground Contact Personalization (GCP) defines a contact surfaces with a `<hindfoot_body>` instead of a `<toes_coordinate>` or `<toes_joint>` in XML
- Treatment Optimization (Tracking, Verification, and Design Optimization) settings have changed significantly due to changes to how states and controls are handled
- Treatment Optimization uses GCV splines to fit data instead of B-splines
- Treatment Optimization includes coordinate accelerations in controls instead of coordinate jerks
