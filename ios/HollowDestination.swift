import SwiftUI

// A NavigationLink's destination type participates in its row's SwiftUI and
// accessibility layout. Keep large Forms out of that type, and create them
// only when SwiftUI asks for the destination body.
struct HollowDestination: View {
    private let makeContent: () -> AnyView

    init<Content: View>(@ViewBuilder _ makeContent: @escaping () -> Content) {
        self.makeContent = { AnyView(makeContent()) }
    }

    var body: some View { makeContent() }
}
