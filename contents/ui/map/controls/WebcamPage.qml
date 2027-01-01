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
    onAddressChanged: {
        tube = "";
        stream = "";
        own = false;
        if (given) {
            take(given);
        } else if (waiting) {
            showWaiting();
        } else {
            open();
        }
    }
    function open() {
        tube = "";
        own = false;
        var id = tubeOf(address);
        if (id === "")
            view.url = address;
        else
            playTube(id);
    }

    // This camera goes through the user's stream script, run by the map
    // (WeatherMapView.qml): given is its answer (streamAnswer.js), when the
    // popup already had it, else it comes later through take(). Without a
    // stream, the page opens as usual.
    property bool useScript: false
    property var given: null
    property bool waiting: false
    property string stream: ""
    // The camera's name, shown before the time.
    property string title: ""
    function take(answer) {
        waiting = false;
        if (answer.url !== "")
            playStream(answer.url, answer.time);
        else if (answer.error !== "")
            showError(answer.error);
        else
            open();
    }
    // Shown from the stream's own server, which then needs to allow no
    // other page (CORS): a local relay of the user's script, say.
    // The time, written over the video: the camera's local time when the
    // script gives it (TIME=, only its shift from our clock is kept,
    // to the quarter of an hour; minutes and seconds are ours), else the
    // one the stream gives (EXT-X-PROGRAM-DATE-TIME).
    // A text as a script of the page has it, that cannot end that script.
    function inPage(text) {
        return JSON.stringify(String(text)).replace(/</g, "\\u003c");
    }
    function playStream(u, time) {
        stream = u;
        var hls = /\.m3u8(\?|$)/i.test(u);
        view.loadHtml("<!DOCTYPE html><meta charset='utf-8'>" +
                "<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}body{box-sizing:border-box;padding-top:44px}" +
                "video,img{display:block;width:100%;height:100%;object-fit:contain;transform-origin:0 0}" +
                "#t{white-space:pre;position:fixed;left:8px;top:52px;padding:2px 8px;border-radius:4px;background:rgba(0,0,0,.6);color:#fff;" +
                "font:600 18px/1.3 sans-serif;font-variant-numeric:tabular-nums;display:none}" +
                // Turning until it plays, and again while it waits for more.
                "#s{position:fixed;left:50%;top:calc(50% + 22px);width:40px;height:40px;margin:-24px 0 0 -24px;border:4px solid rgba(255,255,255,.2);" +
                "border-top-color:#3daee9;border-radius:50%;animation:r .9s linear infinite}@keyframes r{to{transform:rotate(360deg)}}</style>" +
                "<video id=v autoplay muted playsinline></video><div id=t></div><div id=s></div>" +
                "<script>var u=" + inPage(u) + ",nm=" + inPage(title) + ",time=" + inPage(time || "") + ",v=document.getElementById('v'),t=document.getElementById('t'),pdt=null;" +
                "var s=document.getElementById('s');v.addEventListener('playing',function(){s.style.display='none'});v.addEventListener('waiting',function(){s.style.display=''});" +
                // The clock: date of the fragment shown plus the time into it,
                // else the script's start plus the video's time.
                "var shift=null;if(time){var p=time.split(':'),n=new Date(),m=(+p[0]*60+ +p[1])-(n.getHours()*60+n.getMinutes());" +
                "m=((m%1440)+1440)%1440;if(m>720)m-=1440;shift=Math.round(m/15)*15*60000}" +
                "function pad(n){return(n<10?'0':'')+n}" +
                "setInterval(function(){var ms=shift!==null?Date.now()+shift:pdt?pdt.date+(v.currentTime-pdt.start)*1000:null;" +
                "if(!v.currentTime||(ms===null&&!nm)){t.style.display='none';return}var d=ms===null?null:new Date(ms);" +
                "t.textContent=(nm?nm+(d?'  ':''):'')+(d?pad(d.getHours())+':'+pad(d.getMinutes())+':'+pad(d.getSeconds()):'');t.style.display='block'},250);" +
                // As the map's large picture: the wheel zooms under the hand
                // (1/4 to 8 times), a drag moves it then, a double click
                // zooms in twice, with Shift out twice. No page zoom.
                "var tg=v,z=1,tx=0,ty=0,dn=null;" +
                "function pl(){var w=tg.offsetWidth,h=tg.offsetHeight;if(z<=1){tx=(w-z*w)/2;ty=(h-z*h)/2}else{tx=Math.min(0,Math.max(w-z*w,tx));ty=Math.min(0,Math.max(h-z*h,ty))}" +
                "tg.style.transform=z!==1?'translate('+tx+'px,'+ty+'px) scale('+z+')':''}" +
                "function sz(n,cx,cy){var r=tg.getBoundingClientRect(),ox=r.left-tx,oy=r.top-ty,lx=(cx-ox-tx)/z,ly=(cy-oy-ty)/z;" +
                "z=Math.max(.25,Math.min(8,n));if(Math.abs(z-1)<.02)z=1;tx=cx-ox-z*lx;ty=cy-oy-z*ly;pl()}" +
                "addEventListener('wheel',function(e){e.preventDefault();sz(z*Math.pow(1.0015,-e.deltaY),e.clientX,e.clientY)},{passive:false});" +
                "addEventListener('pointerdown',function(e){dn=[e.clientX,e.clientY,tx,ty]});" +
                "addEventListener('pointermove',function(e){if(!dn||e.buttons!==1||z<=1)return;tx=dn[2]+e.clientX-dn[0];ty=dn[3]+e.clientY-dn[1];pl()});" +
                "addEventListener('dblclick',function(e){e.preventDefault();sz(e.shiftKey?z/2:z*2,e.clientX,e.clientY)});" +
                "addEventListener('resize',pl);" +
                // Not a video: an MJPEG stream or a picture
                "v.onerror=function(){s.style.display='none';var i=new Image();i.src=u;v.replaceWith(i);tg=i;z=1;pl()};" +
                // A list not there yet (the script gives its address before
                // its first part): asked again every 2 s for 2 min.
                (hls ? "var until=Date.now()+120000;function go(){var h=new Hls();h.loadSource(u);h.attachMedia(v);" +
                       "h.on(Hls.Events.FRAG_CHANGED,function(e,x){pdt=x.frag.programDateTime?{date:x.frag.programDateTime,start:x.frag.start}:null});" +
                       "h.on(Hls.Events.ERROR,function(e,x){if(x.fatal&&x.type===Hls.ErrorTypes.NETWORK_ERROR&&Date.now()<until){h.destroy();setTimeout(go,2000)}})}" +
                       // hls.js fetched without holding the page: the black
                       // and the wheel are drawn at once, before it comes.
                       "var hj=document.createElement('script');hj.src='https://unpkg.com/hls.js@1.7.5/dist/hls.light.min.js';" +
                       "hj.onload=function(){if(Hls.isSupported())go();else v.src=u};hj.onerror=function(){v.src=u};document.head.appendChild(hj);" : "v.src=u;") +
                "</script>", /^https?:\/\/[^\/]+\//.exec(u)[0]);
    }
    // The player's own wheel on black, drawn at once while the script
    // has not given its stream yet: the same one, at the same place.
    // A page of its own (the wait, an error): let through the navigation
    // filter, as a stream's page is.
    property bool own: false
    function showWaiting() {
        own = true;
        view.loadHtml("<!DOCTYPE html><meta charset='utf-8'><style>html,body{margin:0;height:100%;background:#000;overflow:hidden}" +
                "#s{position:fixed;left:50%;top:calc(50% + 22px);width:40px;height:40px;margin:-24px 0 0 -24px;border:4px solid rgba(255,255,255,.2);" +
                "border-top-color:#3daee9;border-radius:50%;animation:r .9s linear infinite}@keyframes r{to{transform:rotate(360deg)}}</style><div id=s></div>");
    }
    function showError(text) {
        own = true;
        var esc = String(text).replace(/&/g, "&amp;").replace(/</g, "&lt;");
        view.loadHtml("<!DOCTYPE html><meta charset='utf-8'><style>html,body{margin:0;height:100%;background:#000;color:#ccc;" +
                "display:flex;align-items:center;justify-content:center;font:16px sans-serif;text-align:center}</style><p>" + esc + "</p>");
    }
    function playTube(id) {
        tube = id;
        view.loadHtml("<!DOCTYPE html><meta charset='utf-8'><meta name='referrer' content='strict-origin-when-cross-origin'>" +
                "<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}body{box-sizing:border-box;padding-top:44px}iframe{border:0;width:100%;height:100%}</style>" +
                "<iframe allow='autoplay; encrypted-media; picture-in-picture; fullscreen' allowfullscreen referrerpolicy='strict-origin-when-cross-origin'" +
                " src='https://www.youtube-nocookie.com/embed/" + tube + "?autoplay=1&controls=" + (controls ? 1 : 0) + "&iv_load_policy=3&playsinline=1&rel=0'></iframe>", appUrl);
    }
    // The site's own page is shown, not one made here.
    readonly property bool onSite: tube === "" && stream === "" && !own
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

    // Black from the start for a stream, as its player: no white first.
    color: useScript ? "black" : Kirigami.Theme.backgroundColor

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
                if (!page.onSite || !/^[\w-]{11}$/.test(id))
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
        backgroundColor: page.useScript ? "black" : "white"
        settings.fullScreenSupportEnabled: true
        settings.playbackRequiresUserGesture: false
        onLoadingChanged: function (info) {
            if (info.status === WebEngineView.LoadSucceededStatus && page.onSite)
                page.askPicture();
            if (info.status === WebEngineView.LoadStartedStatus && page.onSite) {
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
            if (request.isMainFrame && !/^https?:/.test(String(request.url)) && !(!page.onSite && /^(data|file):/.test(String(request.url))))
                request.reject();
        }
    }
}
