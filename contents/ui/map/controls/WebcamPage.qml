/*
 * Copyright 2026 rcspam
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

import QtQuick
import QtWebEngine
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasmoid

// The page of an embedded webcam, over the whole map: the site as it is,
// with its own player. It keeps nothing (the default profile is off the
// record) and goes with its Loader. A second window opens in the browser,
// and only when clicked.
Rectangle {
    id: page
    property url address
    // A YouTube video: its own embedded player alone, which needs to know the
    // application showing it (its Referer, else error 153), hence the base.
    property string tube: ""
    // Its player's own controls shown (the camera's choice).
    property bool controls: true
    function tubeOf(address) {
        var m = /(?:youtube(?:-nocookie)?\.com\/(?:watch\?(?:[^\s\"'<>]*&)?v=|live\/|embed\/|shorts\/)|youtu\.be\/)([\w-]{11})(?![\w-])/i.exec(String(address));
        return m ? m[1] : "";
    }
    readonly property string appUrl: "https://" + Plasmoid.metaData.pluginId
    onAddressChanged: open()
    function open() {
        tube = "";
        var id = tubeOf(address);
        if (id === "")
            view.url = address;
        else
            playTube(id);
    }

    function playTube(id) {
        tube = id;
        view.loadHtml("<!DOCTYPE html><meta charset='utf-8'><meta name='referrer' content='strict-origin-when-cross-origin'>" +
                "<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}body{box-sizing:border-box;padding-top:44px}iframe{border:0;width:100%;height:100%}</style>" +
                "<iframe allow='autoplay; encrypted-media; picture-in-picture; fullscreen' allowfullscreen referrerpolicy='strict-origin-when-cross-origin'" +
                " src='https://www.youtube-nocookie.com/embed/" + tube + "?autoplay=1&controls=" + (controls ? 1 : 0) + "&iv_load_policy=3&playsinline=1&rel=0'></iframe>", appUrl);
    }
    signal closed
    // The picture the page gives of itself, for its point on the map.
    signal pictureFound(string picture)
    // Asks the page for a value. The answer comes back as a console message and
    // not through runJavaScript's own callback: Qt crashes when that one is
    // answered while the view is being taken down. Asked in a world of its own,
    // where the site has no hand on the console, under a mark it cannot guess.
    readonly property string _mark: "[answer " + Math.random().toString(36).slice(2) + "] "
    property int _askId: 0
    property var _asked: ({})
    function ask(js, answer) {
        var id = ++_askId;
        _asked[id] = answer;
        view.runJavaScript("(function () { var r; try { r = " + js + "; } catch (e) {} console.info('" + _mark + id + " ' + JSON.stringify(r === undefined ? null : r)); })()", WebEngineScript.ApplicationWorld);
    }
    function _answered(text) {
        var cut = text.indexOf(" "), id = text.slice(0, cut), answer = _asked[id];
        delete _asked[id];
        if (answer)
            answer(JSON.parse(text.slice(cut + 1)));
    }
    function askPicture() {
        ask("(function () { var m = document.querySelector('meta[property=\"og:image\"]'); return m ? m.content : ''; })()", function (found) {
            if (found)
                page.pictureFound(found);
        });
    }

    color: Kirigami.Theme.backgroundColor

    // A page whose player is YouTube's: the id of its video, for that player
    // alone. Looked for a few seconds, a page may add it late.
    readonly property string tubeScript: "(function () {" +
        " return Array.prototype.map.call(document.querySelectorAll('iframe[src*=youtube]'), function (f) {" +
        " var m = /youtube(?:-nocookie)?\\.com\\/embed\\/([\\w-]{11})(?![\\w-])/.exec(f.src); return m && m[1] !== 'live_stream' && f.clientWidth > 250 ? m[1] : ''; }).filter(Boolean)[0] || ''; })()"
    Timer {
        id: tubeTimer
        property int tries: 0
        interval: 250
        repeat: true
        onTriggered: {
            if (++tries >= 40)
                stop();
            page.ask(page.tubeScript, function (id) {
                if (page.tube !== "" || !/^[\w-]{11}$/.test(id))
                    return;
                tubeTimer.stop();
                page.pictureFound("https://i.ytimg.com/vi/" + id + "/hqdefault.jpg");
                page.playTube(id);
            });
        }
    }

    // The map under it takes none of the pointer.
    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.AllButtons
        onWheel: function (wheel) { wheel.accepted = true; }
    }

    WebEngineView {
        id: view
        anchors.fill: parent
        backgroundColor: "white"
        settings.fullScreenSupportEnabled: true
        settings.playbackRequiresUserGesture: false
        onLoadingChanged: function (info) {
            if (info.status === WebEngineView.LoadSucceededStatus && page.tube === "")
                page.askPicture();
            if (info.status === WebEngineView.LoadStartedStatus && page.tube === "") {
                page._asked = {};
                tubeTimer.tries = 0;
                tubeTimer.restart();
            }
        }
        onJavaScriptConsoleMessage: function (level, message) {
            if (message.indexOf(page._mark) === 0)
                page._answered(message.slice(page._mark.length));
        }
        settings.localContentCanAccessFileUrls: false
        onFullScreenRequested: function (request) { request.accept(); }
        onContextMenuRequested: function (request) { request.accepted = true; }
        onNewWindowRequested: function (request) {
            if (request.userInitiated && /^https?:/.test(String(request.requestedUrl)))
                Qt.openUrlExternally(request.requestedUrl);
        }
        onNavigationRequested: function (request) {
            if (request.isMainFrame && !/^https?:/.test(String(request.url)) && !(page.tube !== "" && /^(data|file):/.test(String(request.url))))
                request.reject();
        }
    }
}
