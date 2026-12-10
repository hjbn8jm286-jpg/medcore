"""Register the installed desktop bridge with the current user's application menu."""
import os
from pathlib import Path
import shutil
base = Path(os.environ.get('XDG_DATA_HOME') or Path.home()/'.local/share').absolute()
dest = base/'medcore'
icons = base/'icons/hicolor/96x96/apps'
icons.mkdir(parents=True,exist_ok=True)
shutil.copyfile(dest/'icon.png',icons/'medcore.png')
apps = base/'applications'
apps.mkdir(parents=True,exist_ok=True)
command = str(dest/'medcore').replace('\\','\\\\\\\\').replace('"','\\\\"').replace('$','\\\\$').replace('`','\\\\`').replace('%','%%')
(apps/'medcore.desktop').write_text('[Desktop Entry]\nType=Application\nName=MedCore\nComment=医学题库与学习同步\n'
                                    f'Exec="{command}" %u\nMimeType=x-scheme-handler/medcore;\nIcon=medcore\nTerminal=false\nCategories=Education;\n')
