"""Test harness: runs QML scenarios against the real store code with a fake Plasmoid."""
import os, sys, json, shutil, sqlite3, glob, tempfile
SCRATCH = "/tmp/claude-0/-home-claude/234fdc8a-128e-55e4-818f-2a6b66c05fe0/scratchpad"
sys.path.insert(0, SCRATCH + "/pyside")
os.environ["QT_QPA_PLATFORM"] = "offscreen"
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "scripts"))
import gen_settings_store as gen

from PySide6.QtCore import QObject, Property, QUrl, Signal, QCoreApplication, qInstallMessageHandler, QTimer
from PySide6.QtGui import QGuiApplication
from PySide6.QtQml import QQmlEngine, QQmlComponent, QQmlPropertyMap, qmlRegisterSingletonType

ENTRIES = gen.parse()
BOOT = {"instanceUid": "", "storageMode": "", "settingsRevision": 0}

class PlasmoidStub(QObject):
    idChanged = Signal(); confChanged = Signal()
    def __init__(self):
        super().__init__(); self._id = 1; self._conf = None
    def getId(self): return self._id
    def setId(self, v): self._id = v; self.idChanged.emit()
    id = Property(int, getId, setId, notify=idChanged)
    def getConf(self): return self._conf
    def setConf(self, c): self._conf = c; self.confChanged.emit()
    configuration = Property(QObject, getConf, setConf, notify=confChanged)

class World:
    """One 'plasmashell session': the Plasma configuration (appletsrc) and the DB outlive engines."""
    def __init__(self, store_dir=None):
        store_dir = store_dir or "store"
        self.tmp = tempfile.mkdtemp(prefix="awwtest")
        os.environ["XDG_DATA_HOME"] = self.tmp
        self.out = []
        self.store_dir = store_dir
        self.configs = {}      # applet id -> QQmlPropertyMap
        self.engines = []
    def config(self, applet_id, legacy=None):
        if applet_id not in self.configs:
            m = QQmlPropertyMap()
            for e in ENTRIES: m.insert(e["name"], e["d"])
            for k, v in BOOT.items(): m.insert(k, v)
            for k, v in (legacy or {}).items(): m.insert(k, v)
            self.configs[applet_id] = m
        return self.configs[applet_id]
    def run(self, qml, applet_id=1, keep=False, context=None):
        """Run a QML snippet (body of an Item) in a fresh engine; returns list of OUT lines."""
        _cur["id"] = applet_id; _cur["conf"] = self.config(applet_id)
        eng = QQmlEngine()
        eng.setBaseUrl(QUrl.fromLocalFile(HERE + "/"))
        eng.setOfflineStoragePath(self.tmp + "/ls")
        for ip in getattr(self, "import_paths", []): eng.addImportPath(ip)
        for k, v in (context or {}).items(): eng.rootContext().setContextProperty(k, v)
        comp = QQmlComponent(eng)
        extra = "".join('import "file:%s"\n' % p for p in getattr(self, "extra_imports", []))
        src = 'import QtQuick\nimport org.kde.plasma.plasmoid\nimport "%s"\n%s%s' % (self.store_dir if self.store_dir == "store" else "file:" + self.store_dir, extra, qml)
        comp.setData(src.encode(), QUrl.fromLocalFile(getattr(self, "base", HERE) + "/scenario.qml"))
        if comp.isError():
            raise RuntimeError("; ".join(e.toString() for e in comp.errors()))
        obj = comp.create()
        if obj is None:
            raise RuntimeError("; ".join(e.toString() for e in comp.errors()))
        QCoreApplication.processEvents()
        # let timers (flush) run
        loop_end = QTimer(); loop_end.setSingleShot(True)
        res = list(self.out); self.out.clear()
        if keep:
            self.engines.append((eng, obj, comp)); return res, eng, obj
        QCoreApplication.processEvents()
        obj.deleteLater(); eng.deleteLater()
        QCoreApplication.processEvents()
        return res
    def pump(self, ms=80):
        from PySide6.QtCore import QEventLoop
        l = QEventLoop(); QTimer.singleShot(ms, l.quit); l.exec()
    def db_rows(self, uid=None):
        files = glob.glob(self.tmp + "/**/*.sqlite", recursive=True)
        rows = {}
        for f in files:
            c = sqlite3.connect(f)
            try:
                for r in c.execute("select uid,key,kind,value from settings"):
                    if uid is None or r[0] == uid: rows[(r[0], r[1])] = (r[2], r[3])
            except sqlite3.Error: pass
            c.close()
        return rows
    def instances(self):
        out = []
        for f in glob.glob(self.tmp + "/**/*.sqlite", recursive=True):
            c = sqlite3.connect(f)
            try: out += list(c.execute("select uid,applet_id,version,label from instances"))
            except sqlite3.Error: pass
            c.close()
        return out

app = QGuiApplication(sys.argv)
app.setOrganizationName("awwtest"); app.setApplicationName("awwtest")
_cur = {"id": 1, "conf": None}
_keep = []
def _make_plasmoid(engine):
    p = PlasmoidStub(); p.setId(_cur["id"]); p.setConf(_cur["conf"]); _keep.append(p); return p
qmlRegisterSingletonType(PlasmoidStub, "org.kde.plasma.plasmoid", 1, 0, "Plasmoid", _make_plasmoid)

_world = None
def handler(mode, ctx, msg):
    if msg.startswith("OUT "):
        _world.out.append(json.loads(msg[4:]))
    else:
        _world.out.append({"log": msg})
qInstallMessageHandler(handler)
def new_world(store_dir=None):
    global _world
    _world = World(store_dir); return _world

# ---- executable DataSource stub (org.kde.plasma.plasma5support) ----
import subprocess
from PySide6.QtCore import Slot
from PySide6.QtQml import qmlRegisterType
class DataSource(QObject):
    newData = Signal(str, "QVariantMap")
    engineChanged = Signal(); csChanged = Signal()
    def __init__(self, parent=None):
        super().__init__(parent); self._engine = ""; self._cs = []
    def getEngine(self): return self._engine
    def setEngine(self, v): self._engine = v
    engine = Property(str, getEngine, setEngine, notify=engineChanged)
    def getCs(self): return self._cs
    def setCs(self, v): self._cs = v
    connectedSources = Property(list, getCs, setCs, notify=csChanged)
    @Slot(str)
    def connectSource(self, cmd):
        p = subprocess.run(["bash", "-c", cmd], capture_output=True, text=True)
        out = {"stdout": p.stdout, "stderr": p.stderr, "exit code": p.returncode}
        QTimer.singleShot(0, lambda: self.newData.emit(cmd, out))
    @Slot(str)
    def disconnectSource(self, cmd): pass
qmlRegisterType(DataSource, "org.kde.plasma.plasma5support", 1, 0, "DataSource")

def build_uitree():
    """Copy contents/ui to _uitree with i18n() made available (the real one is a Plasma global)."""
    import re
    dst = os.path.join(HERE, "_uitree")
    shutil.rmtree(dst, ignore_errors=True)
    shutil.copytree(os.path.join(HERE, "..", "contents", "ui"), dst)
    shutil.copytree(os.path.join(HERE, "stubs"), os.path.join(dst, "stubs"))
    for rel in ("config/tabs/ConfigBackupTab.qml", "config/backup/FileTransfer.qml", "config/backup/GroupTree.qml"):
        p = os.path.join(dst, rel); s = open(p, encoding="utf-8").read()
        depth = "../" * rel.count("/")
        s = re.sub(r"\bi18n\(", "I18N.i18n(", s)
        s = s.replace("import QtQuick\n", 'import QtQuick\nimport "%sstubs/i18n.js" as I18N\n' % depth, 1)
        open(p, "w", encoding="utf-8").write(s)
    return dst

def drain(w):
    r = list(w.out); w.out.clear()
    w.logs = getattr(w, 'logs', []) + [x['log'] for x in r if 'log' in x]
    return r
def call(obj, name):
    from PySide6.QtCore import QMetaObject, Qt
    QMetaObject.invokeMethod(obj, name, Qt.DirectConnection)
