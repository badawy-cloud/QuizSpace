// Layouts that are built, and which one the app opens with.
//
// The design file's layout is the app's own now: a build that says nothing gets
// it. The flag is still a build-time switch so the older layout can be rendered
// for comparison, and a build can ask for it with
// --dart-define=SECRET_WORD_REFERENCE_LAYOUT=false.
//
// The value is a variable rather than a constant so a test can switch the path
// and render either one. Nothing in the app assigns it.
const bool _secretWordReferenceLayoutFromBuild =
    bool.fromEnvironment('SECRET_WORD_REFERENCE_LAYOUT', defaultValue: true);

bool kSecretWordReferenceLayout = _secretWordReferenceLayoutFromBuild;
