# Drone Autopilot Memory (example: inspection quadcopter)

## [ID: R_low_battery]
**Action:** Rule_Return_On_Low_Battery
**Input:** {Telemetry}
**Logic:** When battery falls below the reserve needed to reach home plus twenty percent, abort the mission and return to home.
**Data_Connections:** [battery], [home], [reserve]
**Access:** Role_Autopilot
**Events:** Trigger_On_Battery_Low

## [ID: R_geofence]
**Action:** Rule_Hold_At_Geofence
**Input:** {Telemetry}
**Logic:** If the next waypoint lies outside the geofence polygon, hold position and request a new plan.
**Data_Connections:** [geofence], [waypoint], [gps]
**Access:** Role_Autopilot
**Events:** Trigger_On_Geofence_Breach

## [ID: R_gps_loss]
**Action:** Rule_Land_On_GPS_Loss
**Input:** {Telemetry}
**Logic:** Without a GPS fix for five seconds, switch to optical flow and land at the current position.
**Data_Connections:** [gps], [optical_flow], [landing]
**Access:** Role_Autopilot
**Events:** Trigger_On_GPS_Loss

## [ID: R_wind_limit]
**Action:** Rule_Abort_On_Wind
**Input:** {Weather}
**Logic:** Sustained wind above the airframe limit aborts the inspection leg; gusts are logged for the maintenance record.
**Data_Connections:** [wind], [airframe], [maintenance]
**Access:** Role_Autopilot
**Events:** Trigger_On_Wind_Limit

## [ID: R_link_loss]
**Action:** Rule_Return_On_Link_Loss
**Input:** {Radio}
**Logic:** If the command link is lost for three seconds, climb to safe altitude and return to home.
**Data_Connections:** [radio], [home], [altitude]
**Access:** Role_Autopilot
**Events:** Trigger_On_Link_Loss

## [ID: R_no_fly]
**Action:** Rule_Avoid_No_Fly_Zone
**Input:** {Airspace}
**Logic:** Temporary flight restrictions loaded before take-off are merged into the geofence.
**Data_Connections:** [airspace], [geofence], [restriction]
**Access:** Role_Autopilot
**Events:** Trigger_On_Airspace_Update

## [ID: S_preflight]
**Action:** Step_Preflight_Check
**Input:** {Checklist}
**Logic:** Before arming, confirm battery health, compass calibration, propeller condition and home position.
**Data_Connections:** [battery], [compass], [home]
**Access:** Role_Pilot
**Events:** Trigger_On_Arm_Request

## [ID: S_inspect_tower]
**Action:** Step_Inspect_Tower
**Input:** {Mission}
**Logic:** Orbit the tower at fixed distance, capture images every ten degrees and tag each with gps and altitude.
**Data_Connections:** [waypoint], [camera], [altitude]
**Access:** Role_Autopilot
**Events:** Trigger_On_Waypoint_Reached

## [ID: S_obstacle]
**Action:** Step_Avoid_Obstacle
**Input:** {Sensors}
**Logic:** A depth camera obstacle closer than three metres stops forward motion and replans around it.
**Data_Connections:** [camera], [obstacle], [waypoint]
**Access:** Role_Autopilot
**Events:** Trigger_On_Obstacle

## [ID: S_landing]
**Action:** Step_Precision_Landing
**Input:** {Sensors}
**Logic:** Descend over the landing marker using optical flow, then disarm after touchdown.
**Data_Connections:** [landing], [optical_flow], [camera]
**Access:** Role_Autopilot
**Events:** Trigger_On_Touchdown

## [ID: M_motor_hours]
**Action:** Maintenance_Motor_Hours
**Input:** {Logbook}
**Logic:** Motors are inspected every fifty flight hours; wind and vibration events count double.
**Data_Connections:** [maintenance], [motor], [vibration]
**Access:** Role_Technician
**Events:** Trigger_On_Logbook_Update

## [ID: M_battery_cycles]
**Action:** Maintenance_Battery_Cycles
**Input:** {Logbook}
**Logic:** Batteries are retired after three hundred cycles or when reserve capacity falls below eighty percent.
**Data_Connections:** [battery], [maintenance], [reserve]
**Access:** Role_Technician
**Events:** Trigger_On_Logbook_Update

## [ID: I_flyaway_0311]
**Action:** Incident_Compass_Interference
**Input:** {Incident}
**Logic:** Compass interference near a steel tower caused drift; fixed by preferring gps heading near metal structures.
**Data_Connections:** [compass], [gps], [airframe]
**Access:** Role_Technician
**Events:** Trigger_On_Incident

## [ID: I_hard_landing_0422]
**Action:** Incident_Hard_Landing
**Input:** {Incident}
**Logic:** Optical flow lost the marker in low light; fixed by adding a lit landing marker check to the preflight.
**Data_Connections:** [landing], [optical_flow], [vibration]
**Access:** Role_Technician
**Events:** Trigger_On_Incident
