import SwiftUI
let a = NSLocalizedString("ns_key", comment: "")
let b = String(localized: "loc_key")
struct V: View { let name = "x"; var body: some View { VStack { Text("text_key"); Text("Hello \(name)"); Text("compact") } } }
func color(_ c: String) -> String { NSLocalizedString("dyn_\(c)", comment: "") }
// "comment_only"
let t = NSLocalizedString("title_long", comment: "")
let m = NSLocalizedString("multi", comment: "")
let e = NSLocalizedString("a = b", comment: "")
let q = NSLocalizedString("esc \"q\"", comment: "")
