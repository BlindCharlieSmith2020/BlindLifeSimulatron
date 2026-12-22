import Foundation
enum SceneID: String, CaseIterable, Identifiable {
 case street, supermarket, rain, house, cane, dream, lidar
 var id: String { rawValue }
 var title: String { switch self {
  case .street: return "Street Crossing simulator"
  case .supermarket: return "Supermarket"
  case .rain: return "Rain Walk"
  case .house: return "Quiet House at Night"
  case .cane: return "Cane Walk"
  case .dream: return "Dream Layer"
  case .lidar: return "LiDAR Room" } }
 var summary: String { switch self {
  case .street: return "Traffic swells, cane taps and an audible signal cycle. Simulator only, never use at a real crossing."
  case .supermarket: return "Fridge hum, trolley rattle, scanner beeps and a PA chime."
  case .rain: return "Rain on a hood, drips, gutter water and wet footsteps."
  case .house: return "Clock, fridge, dog breathing and a house settling at night."
  case .cane: return "Footsteps and cane taps in rhythm, birds and distant traffic."
  case .dream: return "Your surroundings through slow stereo echoes."
  case .lidar: return "Walls, gaps and doorways become panned tones and haptics. Glass can read as a gap. Cane or guide dog stays primary." } }
 var listenFor: String { switch self {
  case .street: return "Listen for traffic surging when the signal changes, and the walk phase double pulse in your hand."
  case .supermarket: return "Listen for cold freezer hum against warmer bakery tones as you tilt."
  case .rain: return "Listen for drips answering the rain and cars spraying past."
  case .house: return "Listen for stillness: clock, fridge and breathing."
  case .cane: return "Listen for cane tap, then footstep, then landmark ticks."
  case .dream: return "Turn slowly and listen to echoes move around you."
  case .lidar: return "A wall is a tone. A doorway is silence shaped like a door, marked by a double tick. Opening or glass: check with your cane." } }
}
