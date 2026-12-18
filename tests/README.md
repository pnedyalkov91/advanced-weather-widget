Tests for the settings store (PySide6 6.x: `pip install PySide6-Essentials`)

    ln -s ../contents/ui/store store
    mkdir store_nodb && cp store/* store_nodb/ && sed -i 's/^import QtQuick.LocalStorage.*/import QtQuick.LocalStorageMissingForTest/' store_nodb/SettingsDb.qml
    ./run_all.sh fresh migrate sync                                   # test_core.py
    for s in clone nodb backup instances bridge; do python3 test_more.py $s; done
    for s in twowidgets seed sharing upgrade status kinds upgrade3 restore peer prune; do python3 test_shared.py $s; done   # shared profile, per-widget place, seeding, schema upgrades, pruning
    for s in cover partial; do python3 test_groups.py $s; done      # groups of settings, partial backup and restore
    python3 test_tree.py                                              # clicks on the group tree
    python3 test_ui.py                                                # Backup tab with stubbed Kirigami / Plasma5Support

Each scenario runs in its own process (QtQuick.LocalStorage keeps connections per process).
harness.py points to a scratch PySide6 install (SCRATCH at the top); adjust it.
