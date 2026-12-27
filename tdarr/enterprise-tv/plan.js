'use strict';

// Edit policy here; regenerate the import templates with node build-flow.js.
const TEST_ONLY = false;
const MIN_VIDEO_BPS = 7_000_000;
const TARGET_RESOLUTION = '1080p';
const VIDEO_CODECS = new Set(['h264', 'vc1']);
const ENCODERS = {
  darwin: { codec: 'hevc_videotoolbox', decode: 'videotoolbox', quality: ['-q:v', '65'] },
  win32: { codec: 'hevc_amf', decode: 'd3d11va', quality: ['-usage', 'transcoding', '-quality', 'quality', '-rc', 'cqp', '-qp_i', '26', '-qp_p', '28'] },
};
const { execFile } = require('node:child_process');
const { promisify } = require('node:util');
const run = promisify(execFile);
const positive = (v) => Number.isFinite(Number(v)) && Number(v) > 0 ? Number(v) : 0;
const streamsOf = (f) => f?.ffProbeData?.streams || [];
const formatOf = (f) => f?.ffProbeData?.format || {};
const isVideo = (s) => s.codec_type === 'video' && Number(s.disposition?.attached_pic || 0) !== 1;
const isTrueHD = (s) => s.codec_type === 'audio' && s.codec_name === 'truehd';

function bitrate(file, video) {
  const format = formatOf(file);
  const tracks = file.mediaInfo?.track || [];
  const general = tracks.find(t => t['@type'] === 'General');
  const miVideo = tracks.find(t => t['@type'] === 'Video');
  const total = positive(format.bit_rate) || positive(general?.OverallBitRate)
    || (positive(format.size) && positive(format.duration) ? 8 * Number(format.size) / Number(format.duration) : 0);
  const candidates = [
    ['ffprobe stream', video.bit_rate], ['Matroska BPS', video.tags?.BPS],
    ['Matroska BPS-eng', video.tags?.['BPS-eng']], ['MediaInfo video', miVideo?.BitRate],
  ];
  for (const [source, value] of candidates) {
    const bps = positive(value);
    if (bps && (!total || bps <= total * 1.02)) return { bps, source };
  }
  return { bps: total, source: total ? 'overall fallback (includes audio)' : 'unknown' };
}

async function probe(args, encoder) {
  // Small real encoder check, not merely an encoder appearing in the compiled list.
  await run(args.ffmpegPath, ['-hide_banner', '-loglevel', 'error', '-f', 'lavfi',
    '-i', 'color=c=black:s=512x512:r=30', '-frames:v', '2', '-c:v', encoder.codec,
    ...encoder.quality, '-an', '-f', 'null', '-'], { timeout: 20000, windowsHide: true });
}

async function buildPlan(args, checkEncoder = probe) {
  const file = args.inputFileObj;
  const original = args.originalLibraryFile || file;
  const log = (message) => args.jobLog('[Enterprise TV] ' + message);
  const result = (outputNumber) => ({ outputFileObj: file, outputNumber, variables: args.variables });
  if (TEST_ONLY && !/^(?:\/work\/test\/|\/Volumes\/TdarrWork\/test\/|W:\/test\/)/i.test(String(original._id).replace(/\\/g, '/'))) {
    throw new Error('TEST flow is restricted to copies under Tdarr work/test');
  }
  const streams = streamsOf(file);
  if (!streams.length) throw new Error('No ffprobe streams available');
  const videos = streams.filter(isVideo);
  const video = videos[0];
  const audio = streams.filter(isTrueHD);
  const rate = video ? bitrate(file, video) : { bps: 0, source: 'no video' };
  const convertVideo = videos.length === 1 && VIDEO_CODECS.has(video.codec_name)
    && file.video_resolution === TARGET_RESOLUTION && rate.bps > MIN_VIDEO_BPS;
  log('video=' + (video?.codec_name || 'none') + ' resolution=' + file.video_resolution
    + ' bitrate=' + rate.bps + ' (' + rate.source + ') videoEncode=' + convertVideo
    + ' TrueHD tracks=' + audio.length);
  if (!convertVideo && !audio.length) {
    log('No conversion required; original untouched');
    return result(2);
  }
  if (!TEST_ONLY && !String(args.userVariables?.global?.sonarrApiKey || '').trim()) {
    throw new Error('Set global variable sonarrApiKey before running production flow');
  }
  let encoder;
  if (convertVideo) {
    encoder = ENCODERS[args.platform || process.platform];
    if (!encoder || String(args.workerType).toLowerCase() !== 'transcodegpu') {
      throw new Error('Hardware HEVC GPU worker required; no CPU video fallback');
    }
    try { await checkEncoder(args, encoder); }
    catch { throw new Error('Hardware encoder test failed: ' + encoder.codec); }
  }
  if (convertVideo && video.codec_name === 'vc1') log('VC-1: software decode, hardware HEVC encode');
  const container = String(file._id).split('.').pop().toLowerCase();
  if (!/^[a-z0-9]+$/.test(container)) throw new Error('Cannot determine original container');
  const expected = [];
  const commandStreams = streams.map(s => {
    const transcodeAudio = isTrueHD(s);
    const transcodeVideo = convertVideo && s.index === video.index;
    const channels = Math.min(positive(s.channels) || 6, 6);
    const outputArgs = transcodeVideo ? ['-c:{outputIndex}', encoder.codec]
      : transcodeAudio ? ['-c:{outputIndex}', 'eac3', '-b:{outputIndex}', '640k',
        '-ac:{outputIndex}', String(channels), '-ar:{outputIndex}', '48000'] : [];
    expected.push({ type: s.codec_type, codec: transcodeVideo ? 'hevc' : transcodeAudio ? 'eac3' : s.codec_name,
      language: s.tags?.language || '', channels: transcodeAudio ? channels : 0,
      sampleRate: transcodeAudio ? 48000 : 0 });
    return { ...s, codec_type: Number(s.disposition?.attached_pic || 0) === 1 ? 'attachment' : s.codec_type,
      removed: false, mapArgs: ['-map', '0:' + s.index], inputArgs: [], outputArgs };
  });
  // Native Tdarr Execute owns progress reporting, cancellation and cache files.
  args.variables.ffmpegCommand = {
    init: true, inputFiles: [], streams: commandStreams, container,
    hardwareDecoding: false, shouldProcess: true,
    overallInputArguments: encoder && video.codec_name !== 'vc1' ? ['-hwaccel', encoder.decode] : [],
    overallOuputArguments: encoder ? encoder.quality.slice() : [],
  };
  args.variables.user ||= {};
  args.variables.user.enterprisePlan = JSON.stringify({ convertVideo, trueHD: audio.length, expected });
  return result(1);
}
module.exports = buildPlan;
module.exports.bitrate = bitrate;
