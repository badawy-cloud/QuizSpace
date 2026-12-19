"""Add Patrol's Android instrumentation runner to the generated project.

`mobile_flutter/android/` is not in this repository. CI runs
`flutter create --platforms=android --project-name badawy --org com.quizspace .`
and then patches what it generated. Patrol drives the device through an Android
instrumentation runner, which the generated project does not have, so this adds
the three things Patrol needs and nothing else:

  * the JUnit entry point that lists and runs the Dart tests,
  * the runner and the orchestrator in `android/app/build.gradle.kts`,
  * the orchestrator dependency.

Idempotent: a second run changes nothing.

Usage: python3 tool/prepare_patrol_android.py
"""

from pathlib import Path

PACKAGE = 'com.quizspace.badawy'
RUNNER = 'pl.leancode.patrol.PatrolJUnitRunner'

root = Path(__file__).resolve().parents[1]
android = root / 'android'

app_gradle = next(
    (path for path in (android / 'app' / 'build.gradle.kts', android / 'app' / 'build.gradle') if path.exists()),
    None,
)
if app_gradle is None:
    raise SystemExit('android/app/build.gradle(.kts) not found: run flutter create first')

kts = app_gradle.suffix == '.kts'
text = app_gradle.read_text(encoding='utf-8')

runner_lines = (
    f'        testInstrumentationRunner = "{RUNNER}"\n'
    '        testInstrumentationRunnerArguments["clearPackageData"] = "true"\n'
    if kts
    else f'        testInstrumentationRunner "{RUNNER}"\n'
    '        testInstrumentationRunnerArguments["clearPackageData"] = "true"\n'
)

if RUNNER not in text:
    marker = '    defaultConfig {\n'
    if marker not in text:
        raise SystemExit('defaultConfig block not found in the generated build file')
    text = text.replace(marker, marker + runner_lines, 1)

    options = (
        '    testOptions {\n'
        '        execution = "ANDROIDX_TEST_ORCHESTRATOR"\n'
        '    }\n'
        if kts
        else '    testOptions {\n'
        '        execution "ANDROIDX_TEST_ORCHESTRATOR"\n'
        '    }\n'
    )
    text = text.replace(marker, options + marker, 1)

    dep = '    androidTestUtil("androidx.test:orchestrator:1.5.1")\n' if kts else '    androidTestUtil "androidx.test:orchestrator:1.5.1"\n'
    deps_marker = 'dependencies {\n'
    if deps_marker in text:
        text = text.replace(deps_marker, deps_marker + dep, 1)
    else:
        # flutter create emits no dependencies block in the app module; a
        # top-level one at the end of the file is the same thing to Gradle.
        text = text.rstrip('\n') + '\n\ndependencies {\n' + dep + '}\n'

    app_gradle.write_text(text, encoding='utf-8')

entry = android / 'app' / 'src' / 'androidTest' / 'java' / Path(*PACKAGE.split('.')) / 'MainActivityTest.java'
entry.parent.mkdir(parents=True, exist_ok=True)
entry.write_text(
    f'''package {PACKAGE};

import androidx.test.platform.app.InstrumentationRegistry;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.junit.runners.Parameterized;
import org.junit.runners.Parameterized.Parameters;
import pl.leancode.patrol.PatrolJUnitRunner;

// Patrol's entry point on the device: it asks the Dart side which tests exist,
// then runs them one at a time so a failure names the test that failed.
@RunWith(Parameterized.class)
public class MainActivityTest {{
    @Parameters(name = "{{0}}")
    public static Object[] testCases() {{
        PatrolJUnitRunner instrumentation = (PatrolJUnitRunner) InstrumentationRegistry.getInstrumentation();
        instrumentation.setUp(MainActivity.class);
        instrumentation.waitForPatrolAppService();
        return instrumentation.listDartTests();
    }}

    public MainActivityTest(String dartTestName) {{
        this.dartTestName = dartTestName;
    }}

    private final String dartTestName;

    @Test
    public void runDartTest() {{
        PatrolJUnitRunner instrumentation = (PatrolJUnitRunner) InstrumentationRegistry.getInstrumentation();
        instrumentation.runDartTest(dartTestName);
    }}
}}
''',
    encoding='utf-8',
)

print(f'patrol runner ready: {app_gradle.name} and {entry.relative_to(root)}')
