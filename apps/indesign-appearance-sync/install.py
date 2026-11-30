#!/usr/bin/env python3
import json
import os
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent
BUNDLE = ROOT / 'build/AppearanceSync.bundle'
HOME = pathlib.Path.home()
APPS = {
    'indesign': {
        'name': 'InDesign',
        'bundle': 'com.adobe.InDesign',
        'script_command': 'do script',
        # Keep the original managed path so upgrades replace it instead of
        # leaving a second startup script that calls the bundle twice.
        'marker': '// InDesign Appearance Sync — managed startup script',
        'file': 'InDesign Appearance Sync.jsx',
        'base': HOME / 'Library/Preferences/Adobe InDesign',
    },
    'illustrator': {
        'name': 'Illustrator',
        'bundle': 'com.adobe.illustrator',
        'script_command': 'do javascript',
        'target': 'illustrator',
        'marker': '// Adobe Appearance Sync — managed startup script (Illustrator)',
        'file': 'Adobe Appearance Sync.jsx',
        'base': HOME / 'Library/Application Support/Adobe/Startup Scripts CC/Illustrator',
    },
    'photoshop': {
        'name': 'Photoshop',
        'bundle': 'com.adobe.Photoshop',
        'script_command': 'do javascript',
        'target': 'photoshop',
        'marker': '// Adobe Appearance Sync — managed startup script (Photoshop)',
        'file': 'Adobe Appearance Sync.jsx',
        'base': HOME / 'Library/Application Support/Adobe/Startup Scripts CC/Adobe Photoshop',
    },
}


def run(app, script):
    call = app['script_command'] + ' ' + json.dumps(script, ensure_ascii=True)
    if app['script_command'] == 'do script':
        call += ' language javascript'
    apple = ('tell application id ' + json.dumps(app['bundle']) +
             '\nwith timeout of 15 seconds\n' + call +
             '\nend timeout\nend tell')
    return subprocess.run(['osascript', '-e', apple], text=True,
                          check=True, capture_output=True).stdout.strip()


def running(app):
    source = 'application id ' + json.dumps(app['bundle']) + ' is running'
    return subprocess.run(['osascript', '-e', source], text=True,
                          capture_output=True).stdout.strip() == 'true'


def startup_paths(app):
    if app['name'] == 'InDesign':
        if running(app):
            panel = run(app, 'app.scriptPreferences.scriptsFolder.fsName;')
            startup = pathlib.Path(panel).parent / 'Startup Scripts' / app['file']
            if not startup.resolve().is_relative_to(app['base'].resolve()):
                sys.exit('Unexpected InDesign startup folder; nothing changed.')
            return [startup]
        return list(app['base'].rglob(app['file'])) if app['base'].exists() else []
    return [app['base'] / app['file']]


def script_for(app):
    target = '#target %s\n' % app['target'] if app.get('target') else ''
    return target + '''#targetengine "AppearanceSync"
(function () {
    var path = %s;
    if ($.global.__appearanceSync && $.global.__appearanceSyncPath !== path) {
        throw Error("Restart %s after moving Appearance Sync.");
    }
    if (!$.global.__appearanceSync) {
        $.global.__appearanceSync = new ExternalObject('lib:' + path);
        $.global.__appearanceSyncPath = path;
    }
    $.global.__appearanceSync.appearanceSyncStart();
    return 'enabled';
})();''' % (json.dumps(str(BUNDLE), ensure_ascii=True), app['name'])


def install(app):
    if not running(app):
        sys.exit('Open Adobe %s first, then run this installer.' % app['name'])
    if not BUNDLE.is_dir():
        sys.exit('Build the bundle first using ./build.sh.')
    startup = startup_paths(app)[0]
    if startup.exists() and not startup.read_text().startswith(app['marker']):
        sys.exit('Different startup script found at %s; nothing changed.' % startup)
    js = script_for(app)
    result = run(app, js)
    if result != 'enabled':
        sys.exit('Unable to enable appearance sync in %s: %s' % (app['name'], result))
    startup.parent.mkdir(parents=True, exist_ok=True)
    temp = startup.with_suffix('.jsx.tmp')
    temp.write_text(app['marker'] + '\n' + js + '\n', encoding='utf-8')
    os.replace(temp, startup)
    print('Enabled appearance sync in Adobe %s and installed its startup script.' % app['name'])


def uninstall(app):
    for startup in startup_paths(app):
        if startup.exists():
            if not startup.read_text().startswith(app['marker']):
                sys.exit('Different startup script found at %s; nothing removed.' % startup)
            startup.unlink()
    if running(app):
        stop = ('#targetengine "AppearanceSync"\n'
                'if ($.global.__appearanceSync) { $.global.__appearanceSync.appearanceSyncStop(); } "disabled";')
        run(app, stop)
    print('Disabled appearance sync in Adobe %s and removed its startup script.' % app['name'])


def main():
    args = sys.argv[1:]
    uninstall_mode = bool(args and args[0] == '--uninstall')
    if uninstall_mode:
        args = args[1:]
    if not args:
        args = ['illustrator']
    if any(name not in APPS for name in args):
        sys.exit('Usage: ./install.py [indesign|illustrator|photoshop ...] or '
                 './install.py --uninstall [indesign|illustrator|photoshop ...]')
    for name in args:
        (uninstall if uninstall_mode else install)(APPS[name])


if __name__ == '__main__':
    main()
