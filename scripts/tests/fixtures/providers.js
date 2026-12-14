'use strict';
// Made-up answers of the weather APIs, in the shape each provider reads (checked against the parsers, not recorded from the
// live services). Every value comes from a plain formula so a number in a test can be checked by hand:
//   the "day" is 2026-06-15 (a Monday), the first hour is 10:00 UTC, the curve is  temp = 12 + 2 * hour / 3  (rounded to 0.1).
// 72 hourly entries cover three days (15th, 16th, 17th); rain falls from 12:00 to 14:59.

const DAY0 = Date.UTC(2026, 5, 15, 0, 0, 0);
const r1 = (x) => Math.round(x * 10) / 10;
const temp = (h) => r1(12 + (2 * h) / 3);
const rainy = (h) => h >= 12 && h < 15;
const iso = (ms) => new Date(ms).toISOString().replace('.000Z', 'Z');
const ymd = (ms) => new Date(ms).toISOString().substring(0, 10);
const pad = (n) => String(n).padStart(2, '0');
/** [{ms, day, hour}] for 72 hours from midnight of the 15th (Open-Meteo, Visual Crossing, WeatherAPI start at 00:00). */
const hours = (from = 0) => Array.from({ length: 72 - from }, (_, i) => { const ms = DAY0 + (from + i) * 3600e3; return { ms, date: ymd(ms), hour: new Date(ms).getUTCHours() }; });
const dates = ['2026-06-15', '2026-06-16', '2026-06-17', '2026-06-18', '2026-06-19'];

// ---------------------------------------------------------------------------------------------- met.no
function metNo() {
  const ts = hours(10).map(({ ms, hour: h }, i) => ({
    time: iso(ms),
    data: {
      instant: { details: { air_temperature: temp(h), relative_humidity: 40 + h, air_pressure_at_sea_level: 1010 + (i % 5), wind_speed: 2 + (i % 4), wind_from_direction: (i * 15) % 360, dew_point_temperature: r1(temp(h) - 5), ultraviolet_index_clear_sky: h >= 6 && h <= 18 ? 5 : 0 } },
      next_1_hours: { summary: { symbol_code: rainy(h) ? 'rain' : 'clearsky_day' }, details: { precipitation_amount: rainy(h) ? 0.5 : 0, probability_of_precipitation: rainy(h) ? 60 : 0 } },
    },
  }));
  return { type: 'Feature', properties: { timeseries: ts } };
}

// ---------------------------------------------------------------------------------------------- Open-Meteo
function openMeteo({ nullUv = false } = {}) {
  const hs = hours();
  const daily = (f) => dates.map((_, i) => f(i));
  return {
    utc_offset_seconds: 10800,
    current: { temperature_2m: 21.4, apparent_temperature: 20.9, relative_humidity_2m: 48, weather_code: 3, wind_speed_10m: 12.6, wind_direction_10m: 250, pressure_msl: 1013.2, surface_pressure: 950.1, dew_point_2m: 9.8, visibility: 24140, is_day: 1, precipitation: 0.2, uv_index: nullUv ? null : 5.6, snow_depth: 0.02 },
    daily: {
      time: dates, weather_code: daily((i) => [3, 61, 0, 1, 2][i]), temperature_2m_max: daily((i) => 24 + i), temperature_2m_min: daily((i) => 12 + i),
      sunrise: dates.map((d) => d + 'T05:31'), sunset: dates.map((d) => d + 'T20:41'), precipitation_sum: daily((i) => [0.2, 3.4, 0, 0, 1.1][i]), snowfall_sum: daily(() => 0),
      precipitation_probability_max: daily((i) => 10 * i + 5), wind_speed_10m_max: daily((i) => 20 + i), wind_direction_10m_dominant: daily((i) => 200 + 10 * i),
      uv_index_max: daily(() => 7.5), pressure_msl_mean: daily((i) => 1012 + i), visibility_mean: daily(() => 30000),
    },
    hourly: {
      time: hs.map(({ date, hour }) => `${date}T${pad(hour)}:00`), temperature_2m: hs.map((x) => temp(x.hour)), weather_code: hs.map((x) => (rainy(x.hour) ? 61 : 1)),
      wind_speed_10m: hs.map((x) => 10 + (x.hour % 5)), wind_direction_10m: hs.map((x) => (x.hour * 15) % 360), relative_humidity_2m: hs.map((x) => 40 + x.hour),
      precipitation_probability: hs.map((x) => (rainy(x.hour) ? 60 : 0)), precipitation: hs.map((x) => (rainy(x.hour) ? 0.5 : 0)), pressure_msl: hs.map((x) => 1010 + (x.hour % 3)),
      visibility: hs.map(() => 20000), uv_index: hs.map((x) => (x.hour >= 6 && x.hour <= 18 ? 4.5 : 0)),
    },
  };
}

// ---------------------------------------------------------------------------------------------- OpenWeather (3-hourly /forecast + /weather)
function openWeatherNow() {
  return { main: { temp: 20.3, feels_like: 19.8, humidity: 52, pressure: 1014, grnd_level: 955 }, wind: { speed: 3.5, deg: 240 }, visibility: 10000, rain: { '1h': 0.3 }, weather: [{ id: 500 }], timezone: 10800, sys: { sunrise: Date.UTC(2026, 5, 15, 2, 31) / 1000, sunset: Date.UTC(2026, 5, 15, 17, 41) / 1000 } };
}
function openWeatherForecast() {
  const list = [];
  for (let i = 0; i < 40; i++) {                                        // 5 days, every 3 hours from 2026-06-15 12:00 UTC
    const ms = DAY0 + (12 + 3 * i) * 3600e3, h = new Date(ms).getUTCHours();
    list.push({ dt: ms / 1000, main: { temp: temp(h), temp_max: temp(h) + 1, temp_min: temp(h) - 1, humidity: 40 + h }, wind: { speed: 2 + (i % 4), deg: (i * 30) % 360 }, pop: rainy(h) ? 0.6 : 0, rain: rainy(h) ? { '3h': 1.5 } : undefined, snow: undefined, weather: [{ id: rainy(h) ? 500 : 800 }] });
  }
  return { list };
}

// ---------------------------------------------------------------------------------------------- WeatherAPI
function weatherApi() {
  const days = dates.map((date, d) => ({
    date, astro: { sunrise: '05:31 AM', sunset: '08:41 PM' },
    day: { maxtemp_c: 24 + d, mintemp_c: 12 + d, condition: { code: [1003, 1189, 1000, 1000, 1030][d] }, totalprecip_mm: [0.2, 3.4, 0, 0, 1.1][d], totalsnow_cm: 0, daily_chance_of_rain: 10 * d + 5, maxwind_kph: 20 + d },
    hour: Array.from({ length: 24 }, (_, h) => ({ time_epoch: (DAY0 + (d * 24 + h) * 3600e3) / 1000, temp_c: temp(h), condition: { code: rainy(h) ? 1189 : 1000 }, wind_kph: 10 + (h % 5), wind_degree: (h * 15) % 360, humidity: 40 + h, chance_of_rain: rainy(h) ? 60 : 0, precip_mm: rainy(h) ? 0.5 : 0 })),
  }));
  return { location: { localtime: '2026-06-15 13:30', localtime_epoch: Date.UTC(2026, 5, 15, 10, 30) / 1000 },
    current: { temp_c: 21.4, feelslike_c: 20.9, humidity: 48, pressure_mb: 1013, wind_kph: 12.6, wind_degree: 250, dewpoint_c: 9.8, vis_km: 10, precip_mm: 0.2, uv: 5, condition: { code: 1003 }, is_day: 1 },
    forecast: { forecastday: days }, alerts: { alert: [] } };
}

// ---------------------------------------------------------------------------------------------- Visual Crossing
function visualCrossing() {
  const days = dates.map((datetime, d) => ({
    datetime, tempmax: 24 + d, tempmin: 12 + d, icon: ['partly-cloudy-day', 'rain', 'clear-day', 'clear-day', 'fog'][d], precip: [0.2, 3.4, 0, 0, 1.1][d], snow: 0, precipprob: 10 * d + 5, windspeed: 20 + d, winddir: 200 + 10 * d,
    hours: Array.from({ length: 24 }, (_, h) => ({ datetime: `${pad(h)}:00:00`, temp: temp(h), icon: rainy(h) ? 'rain' : 'clear-day', windspeed: 10 + (h % 5), winddir: (h * 15) % 360, humidity: 40.4 + h, precipprob: rainy(h) ? 59.6 : 0, precip: rainy(h) ? 0.5 : 0 })),
  }));
  return { tzoffset: 3, days, alerts: [],
    currentConditions: { temp: 21.4, feelslike: 20.9, humidity: 48, windspeed: 12.6, winddir: 250, pressure: 1013, dew: 9.8, visibility: 10, precip: 0.2, uvindex: 5, snowdepth: 0, icon: 'partly-cloudy-day', sunrise: '05:31:02', sunset: '20:41:10' } };
}

// ---------------------------------------------------------------------------------------------- Pirate Weather
function pirateWeather() {
  const hs = hours();
  return { offset: 3, alerts: [],
    currently: { temperature: 21.4, apparentTemperature: 20.9, humidity: 0.48, windSpeed: 12.6, windBearing: 250, pressure: 1013, dewPoint: 9.8, visibility: 10, precipIntensity: 0.2, uvIndex: 5, icon: 'partly-cloudy-day', airQualityIndex: 35, pm10: 20, pm25: 9, ozoneConcentration: 60, no2Concentration: 12, so2Concentration: 2, coConcentration: 300 },
    daily: { data: dates.map((_, d) => ({ time: (DAY0 + d * 24 * 3600e3) / 1000, temperatureMax: 24 + d, temperatureMin: 12 + d, icon: ['partly-cloudy-day', 'rain', 'clear-day', 'clear-day', 'fog'][d], precipAccumulation: [0.2, 3.4, 0, 0, 1.1][d], snowAccumulation: 0, precipProbability: (10 * d + 5) / 100, windSpeed: 20 + d, windBearing: 200 + 10 * d, sunriseTime: Date.UTC(2026, 5, 15 + d, 2, 31) / 1000, sunsetTime: Date.UTC(2026, 5, 15 + d, 17, 41) / 1000 })) },
    hourly: { data: hs.map((x) => ({ time: x.ms / 1000, temperature: temp(x.hour), icon: rainy(x.hour) ? 'rain' : 'clear-day', windSpeed: 10 + (x.hour % 5), windBearing: (x.hour * 15) % 360, humidity: (40 + x.hour) / 100, precipProbability: rainy(x.hour) ? 0.6 : 0, precipIntensity: rainy(x.hour) ? 0.5 : 0 })) } };
}

// ---------------------------------------------------------------------------------------------- QWeather (three separate answers: /now, /7d, /72h)
function qWeatherNow() {
  return { code: '200', updateTime: '2026-06-15T13:35+03:00', now: { obsTime: '2026-06-15T13:30+03:00', temp: '21', feelsLike: '20', humidity: '48', pressure: '1013', windSpeed: '13', wind360: '250', dew: '9', vis: '10', precip: '0.2', icon: '101' } };
}
function qWeatherDaily() {
  return { code: '200', updateTime: '2026-06-15T13:35+03:00', daily: dates.map((fxDate, d) => ({ fxDate, sunrise: '05:31', sunset: '20:41', tempMax: String(24 + d), tempMin: String(12 + d), iconDay: ['101', '305', '100', '100', '501'][d], precip: ['0.2', '3.4', '0.0', '0.0', '1.1'][d], uvIndex: '7', pop: String(10 * d + 5), windSpeed: String(20 + d), wind360: String(200 + 10 * d) })) };
}
function qWeatherHourly() {
  const hs = hours();
  return { code: '200', hourly: hs.map((x) => ({ fxTime: `${x.date}T${pad(x.hour)}:00+00:00`, temp: String(temp(x.hour)), icon: rainy(x.hour) ? '305' : '100', windSpeed: String(10 + (x.hour % 5)), wind360: String((x.hour * 15) % 360), humidity: String(40 + x.hour), pressure: '1010', precip: rainy(x.hour) ? '0.5' : '0.0', pop: rainy(x.hour) ? '60' : '0', dew: String(temp(x.hour) - 5) })) };
}

module.exports = { metNo, openMeteo, openWeatherNow, openWeatherForecast, weatherApi, visualCrossing, pirateWeather, qWeatherNow, qWeatherDaily, qWeatherHourly, dates };
