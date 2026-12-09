import SwiftUI

struct ContentView: View {
    @Environment(AppController.self) private var controller

    var body: some View {
        @Bindable var controller = controller
        TabView(selection: $controller.screen) {
            BlogsView(controller: controller.library,
                      onConnect: { controller.screen = .settings },
                      onSelect: controller.showPosts)
                .tabItem { Label("Blogs", systemImage: "books.vertical") }
                .tag(AppScreen.blogs)
            PostsView(controller: controller.library,
                      onConnect: { controller.screen = .settings },
                      onManageBlogs: { controller.screen = .blogs })
                .tabItem { Label("Posts", systemImage: "square.and.pencil") }
                .tag(AppScreen.posts)
            SettingsView(controller: controller.account,
                         draftCount: controller.library.draftCount,
                         isLibraryBusy: controller.library.isBusy,
                         onSignIn: controller.signIn, onSignOut: controller.signOut)
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppScreen.settings)
        }
        .overlay {
            if controller.account.isRestoring {
                ProgressView("Opening your library…")
                    .padding(28)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .task { await controller.start() }
    }
}
