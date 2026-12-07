/// One fixed speed-camera site used by a predefined alarm set.
class SpeedCameraSite {
  const SpeedCameraSite({
    required this.label,
    required this.latitude,
    required this.longitude,
    this.isSchoolZone = false,
  });

  final String label;
  final double latitude;
  final double longitude;

  /// School-zone cameras use weekdays 7:00–17:00; corridor cameras are 24/7.
  final bool isSchoolZone;
}

/// Predefined alarm sets toggled from the app drawer.
abstract final class SpeedCameraSets {
  static const double defaultRadiusMeters = 300;

  /// School-zone active window: 7:00–17:00 (minutes since midnight).
  static const int schoolWindowStartMinute = 7 * 60;
  static const int schoolWindowEndMinute = 17 * 60;

  static const String bellevueId = "bellevue_speed";
  static const String seattleId = "seattle_speed";


  static const List<SpeedCameraSite> bellevue = [
    SpeedCameraSite(label: "Bellevue speed: 148th Ave NE", latitude: 47.620500, longitude: -122.142900),
    SpeedCameraSite(label: "Bellevue speed: NE 8th St", latitude: 47.617300, longitude: -122.118200),
    SpeedCameraSite(label: "Bellevue speed: Forest Dr SE near SE 60th", latitude: 47.549800, longitude: -122.154500),
    SpeedCameraSite(label: "Bellevue speed: Forest Dr SE near Coal Creek", latitude: 47.559800, longitude: -122.168800),
    SpeedCameraSite(label: "Bellevue speed: Bellevue Way SE P&R", latitude: 47.585800, longitude: -122.191400),
    SpeedCameraSite(label: "Bellevue speed: Coal Creek Pkwy SE", latitude: 47.555500, longitude: -122.169500),
    SpeedCameraSite(label: "Bellevue speed: 116th Ave NE", latitude: 47.628500, longitude: -122.183800),
    // City designations: WB NE 8th @ 143rd; WB SE 8th @ 143rd Pl; NB WLSP @ 181st.
    // Coords from Nominatim intersection / block addresses (not school building centroids).
    SpeedCameraSite(label: "Bellevue school: Stevenson/Odle NE 8th", latitude: 47.617020, longitude: -122.149070, isSchoolZone: true),
    SpeedCameraSite(label: "Bellevue school: Lake Hills SE 8th", latitude: 47.602720, longitude: -122.149140, isSchoolZone: true),
    SpeedCameraSite(label: "Bellevue school: Sunset W Lake Sammamish", latitude: 47.570280, longitude: -122.100400, isSchoolZone: true),
  ];

  static const List<SpeedCameraSite> seattle = [
    SpeedCameraSite(label: "Seattle school: EB NE 75th St @ Eckstein School", latitude: 47.682981, longitude: -122.296494, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: EB NW 80 St @ Whittier Elementary School", latitude: 47.686842, longitude: -122.373979, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: EB S Orcas St @ Dearborn Park Elementary", latitude: 47.550880, longitude: -122.298549, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: EB SW Roxbury St @ Holy Family Elementary", latitude: 47.517293, longitude: -122.360667, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB 23rd Ave @ Garfield High School", latitude: 47.603617, longitude: -122.302372, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB 24th Ave E @ Montlake Elementary", latitude: 47.639346, longitude: -122.301898, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB 35th Ave SW @ Our Lady of Guadalupe School", latitude: 47.538330, longitude: -122.376469, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB 5th Ave NE @ Olympic View Elementary", latitude: 47.696627, longitude: -122.323175, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB Beacon Ave S @ Rainier View Elementary", latitude: 47.497589, longitude: -122.262271, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB Boren Ave S @ Bailey Gatzert Elementary", latitude: 47.599855, longitude: -122.315392, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB Delridge Way SW @ STEM at Boren", latitude: 47.545172, longitude: -122.361659, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB Fauntleroy Way SW @ Fairmount Park Elementary School", latitude: 47.551228, longitude: -122.381631, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB Fauntleroy Way SW @ Gatewood Elementary", latitude: 47.539074, longitude: -122.390847, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB Greenwood Ave N @ Broadview-Thomson K-8", latitude: 47.723437, longitude: -122.355370, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB M L King Jr Way S @ Thurgood Marshall Elementary", latitude: 47.589663, longitude: -122.297484, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: NB Rainier Ave S @ South Shore K-8 School", latitude: 47.524950, longitude: -122.269911, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB 15th Ave S @ Mercer Middle School", latitude: 47.565012, longitude: -122.313617, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB 1st Ave NE @ Northgate Elementary", latitude: 47.716750, longitude: -122.328966, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB 24th Ave E @ Montlake Elementary", latitude: 47.641162, longitude: -122.302185, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB 35th Ave SW @ Our Lady of Guadalupe School", latitude: 47.541138, longitude: -122.376666, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB 5th Ave NE @ Olympic View Elementary", latitude: 47.698708, longitude: -122.323183, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB Beacon Ave S @ Rainier View Elementary", latitude: 47.499718, longitude: -122.266319, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB Boren Ave @ Bailey Gatzert Elementary", latitude: 47.602223, longitude: -122.318510, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB Delridge Way SW @ STEM at Boren", latitude: 47.550927, longitude: -122.363133, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB Fauntleroy Way SW @ Fairmount Park Elementary School", latitude: 47.552896, longitude: -122.381761, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB Fauntleroy Way SW @ Gatewood Elementary", latitude: 47.540722, longitude: -122.390342, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB Greenwood Ave N @ Broadview-Thomson K-8", latitude: 47.725641, longitude: -122.355685, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB M L King Jr Way S @ Thurgood Marshall Elementary", latitude: 47.592980, longitude: -122.297953, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SB Rainier Ave S @ South Shore K-8 School", latitude: 47.524238, longitude: -122.270067, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF086 Rainier Valley Leadership Academy", latitude: 47.547066, longitude: -122.276601, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF087 Rainier Valley Leadership Academy", latitude: 47.549587, longitude: -122.277253, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF088 Tops K-8", latitude: 47.641869, longitude: -122.323419, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF089 Tops K-8", latitude: 47.644053, longitude: -122.323354, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF090 Hamilton Middle", latitude: 47.656210, longitude: -122.336166, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF091 Hamilton Middle", latitude: 47.657595, longitude: -122.336352, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF092 Hazel Wolf K-8 ESTEM School", latitude: 47.713574, longitude: -122.317881, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF093 Hazel Wolf K-8 ESTEM School", latitude: 47.714575, longitude: -122.318086, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF094 Nathan Hale High", latitude: 47.707245, longitude: -122.290725, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF095 Nathan Hale High", latitude: 47.709039, longitude: -122.290880, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF096 West Seattle High", latitude: 47.575147, longitude: -122.386668, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF097 West Seattle High", latitude: 47.580352, longitude: -122.386713, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF098 Bertschi School", latitude: 47.637109, longitude: -122.320001, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF099 Bertschi School", latitude: 47.640041, longitude: -122.320167, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF102 Our Lady of the Lake School", latitude: 47.692501, longitude: -122.290561, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF103 Our Lady of the Lake School", latitude: 47.694428, longitude: -122.290742, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF104 Bryant Elementary", latitude: 47.671644, longitude: -122.290161, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF105 Bryant Elementary", latitude: 47.672666, longitude: -122.290322, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF106 Greenwood Elementary", latitude: 47.686605, longitude: -122.360585, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF107 Greenwood Elementary", latitude: 47.688486, longitude: -122.360749, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF108 Alki Elementary", latitude: 47.575807, longitude: -122.409142, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF109 Alki Elementary", latitude: 47.576517, longitude: -122.407263, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF110 BF Day Elementary", latitude: 47.652510, longitude: -122.349833, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF111 BF Day Elementary", latitude: 47.657327, longitude: -122.350077, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF112 John Rogers Elementary", latitude: 47.708307, longitude: -122.287760, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF113 John Rogers Elementary", latitude: 47.708339, longitude: -122.283823, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF114 View Ridge Elementary", latitude: 47.679359, longitude: -122.277729, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF115 View Ridge Elementary", latitude: 47.679457, longitude: -122.273330, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF116 View Ridge Elementary", latitude: 47.682983, longitude: -122.277411, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF117 View Ridge Elementary", latitude: 47.683113, longitude: -122.275706, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF118 Viewlands Elementary", latitude: 47.704008, longitude: -122.360724, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF119 Viewlands Elementary", latitude: 47.708302, longitude: -122.360922, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF120 West Woodland Elementary", latitude: 47.669073, longitude: -122.360741, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF121 West Woodland Elementary", latitude: 47.671803, longitude: -122.360889, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: SEAF122 West Woodland Elementary", latitude: 47.668762, longitude: -122.362596, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: WB E Yesler Way @ Bailey Gatzert Elementary", latitude: 47.601744, longitude: -122.312732, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: WB NE 75th St @ Eckstein School", latitude: 47.683109, longitude: -122.292184, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: WB NW 80 St @ Whittier Elementary School", latitude: 47.686919, longitude: -122.371570, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: WB S Columbian Way @ Mercer Middle School", latitude: 47.561432, longitude: -122.309893, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: WB S Orcas St @ Dearborn Park Elementary", latitude: 47.550932, longitude: -122.295669, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle school: WB SW Roxbury St @ Holy Family Elementary", latitude: 47.517436, longitude: -122.357692, isSchoolZone: true),
    SpeedCameraSite(label: "Seattle speed: Sand Point Way NE near NE 77th", latitude: 47.684491, longitude: -122.264422),
    SpeedCameraSite(label: "Seattle speed: Rainier Ave S near S Norfolk", latitude: 47.513246, longitude: -122.263957),
    SpeedCameraSite(label: "Seattle speed: E Marginal Way S near S Hudson", latitude: 47.557690, longitude: -122.339066),
    SpeedCameraSite(label: "Seattle speed: Rainier Ave S near S Grand", latitude: 47.586892, longitude: -122.304545),
  ];

  static List<SpeedCameraSite> sitesFor(String setId) => switch (setId) {
        bellevueId => bellevue,
        seattleId => seattle,
        _ => const [],
      };

  static String titleFor(String setId) => switch (setId) {
        bellevueId => "Bellevue speed cameras",
        seattleId => "Seattle speed cameras",
        _ => setId,
      };
}
