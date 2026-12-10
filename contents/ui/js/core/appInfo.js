/*
 * Copyright 2026 Petar Nedyalkov
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public License as
 * published by the Free Software Foundation; either version 2 of
 * the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://gnu.org>.
 */

.pragma library

/**
 * appInfo.js - facts about the widget itself that more than one file needs.
 *
 * USER_AGENT is sent with every outgoing web request. Some services require
 * an identifying User-Agent with a contact (met.no's Terms of Service do), so
 * it names the project and its repository. Keep the version in step with
 * metadata.json when releasing.
 */
var USER_AGENT = "AdvancedWeatherWidget/2.0.0 github.com/pnedyalkov91/advanced-weather-widget";
