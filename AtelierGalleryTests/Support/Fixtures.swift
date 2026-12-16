import Foundation

/// Response bodies written straight from contract v1.
nonisolated enum Fixtures {
  static let info = """
    {"api":"atelier-gallery","version":1,"server_name":"Studio Mac","app_version":"3.4.1","thumbnail_sizes":["small","large"]}
    """

  static let projects = """
    {"projects":[
      {"id":"UG9ydHJhaXRz","name":"Portraits","last_modified":"2026-12-14T10:30:00Z","is_current":true,
       "image_count":3000,"cover_image_id":"4211"},
      {"id":"Q2Fmw6k","name":"Café","last_modified":"2026-12-01T08:00:00.125Z","is_current":false,"image_count":null,"cover_image_id":null},
      {"id":"RW1wdHk","name":"Empty","last_modified":"2026-11-01T08:00:00Z","is_current":false}
    ]}
    """

  static let image = """
    {"id":"4211","kind":"image","width":832,"height":1216,"created_at":"2026-12-14T10:29:58.123456Z",
     "prompt":"A portrait","negative_prompt":"","model":"H3 Image","seed":42,"rating":4,"is_video":false,
     "video":null,"is_depth_map":false}
    """

  static let video = """
    {"id":"4210","kind":"video","width":1024,"height":576,"created_at":"2026-12-14T10:29:00Z",
     "prompt":"Rain","negative_prompt":"blur","model":"LTX","seed":7,"rating":0,"is_video":true,
     "video":{"duration_seconds":4.5,"frame_count":108,"fps":24,"imported":true},"is_depth_map":false}
    """

  static let page = """
    {"images":[\(image),\(video)],"next_cursor":"djE6MTc5NzAwMDAwMDAwMDAwMDo0MjEw","total":3000}
    """

  static func error(_ code: String, _ message: String = "Nope") -> String {
    #"{"error":{"code":"\#(code)","message":"\#(message)"}}"#
  }
}
