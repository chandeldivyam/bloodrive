// A throwaway: SwiftUI fields that say when their text has changed.
import SwiftUI

func did(_ s: String) { print(s); fflush(stdout) }

struct Fields: View {
    @State var email = ""
    @State var secret = ""
    @State var name = ""
    @State var note = ""
    @State var plain = ""
    var body: some View {
        VStack(alignment: .leading) {
            TextField("Email", text: $email).textFieldStyle(.roundedBorder).onChange(of: email) { did("email = \(email)") }
            Button("Continue") { did("continue") }.disabled(email.isEmpty)
            TextField("Plain", text: $plain).textFieldStyle(.plain).onChange(of: plain) { did("plain = \(plain)") }
            SecureField("Secret", text: $secret).onChange(of: secret) { did("secret = \(secret)") }
            Form { TextField("Name", text: $name, prompt: Text("Ada")).onChange(of: name) { did("name = \(name)") } }
            TextEditor(text: $note).accessibilityLabel("Note").frame(height: 60).onChange(of: note) { did("note = \(note)") }
            Text(verbatim: "email: \(email), plain: \(plain), name: \(name), note: \(note)")
        }.padding().frame(width: 460, height: 420)
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { NSApp.setActivationPolicy(.regular); NSApp.activate() }
}

@main struct Main: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene { Window("Fields", id: "fields") { Fields() } }
}
