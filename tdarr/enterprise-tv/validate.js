'use strict';
const fs = require('node:fs');
const positive = (v) => Number.isFinite(Number(v)) && Number(v) > 0 ? Number(v) : 0;
const format = f => f?.ffProbeData?.format || {};
const duration = f => positive(format(f).duration) || positive(f?.duration);
function bytes(f) {
  try { return fs.statSync(f._id).size; } catch {}
  return positive(format(f).size);
}
function validate(args) {
  const plan = JSON.parse(args.variables.user?.enterprisePlan || 'null');
  const orig = args.originalLibraryFile;
  const out = args.inputFileObj;
  const log = (s) => args.jobLog('[Enterprise TV] ' + s);
  if (!plan || !orig || !out || orig._id === out._id) throw new Error('Missing plan or independent cache output');
  const fail = msg => { throw new Error('Validation failed; original retained: ' + msg); };
  const oldDuration = duration(orig), newDuration = duration(out);
  const ratio = newDuration / oldDuration;
  if (!oldDuration || !newDuration || ratio < 0.995 || ratio > 1.005) fail('duration ratio ' + ratio);
  const actual = out.ffProbeData?.streams || [];
  if (actual.length !== plan.expected.length) fail('stream count changed');
  for (let i = 0; i < actual.length; i++) {
    const s = actual[i], e = plan.expected[i];
    if (s.codec_type !== e.type || s.codec_name !== e.codec) fail('stream ' + i + ' expected ' + e.type + '/' + e.codec);
    if (e.language && String(s.tags?.language || '').toLowerCase() !== e.language.toLowerCase()) fail('stream ' + i + ' language changed');
    if (e.channels && Number(s.channels) !== e.channels) fail('stream ' + i + ' channel count');
    if (e.sampleRate && Number(s.sample_rate) !== e.sampleRate) fail('stream ' + i + ' sample rate');
  }
  if (actual.some(s => s.codec_type === 'audio' && s.codec_name === 'truehd')) fail('TrueHD remains');
  const oldBytes = bytes(orig), newBytes = bytes(out);
  if (!oldBytes || !newBytes) fail('unable to determine file sizes');
  log('Duration ratio=' + ratio.toFixed(5) + ', size ratio=' + (newBytes / oldBytes).toFixed(4));
  if (!plan.trueHD && newBytes >= oldBytes) {
    log('Video-only output not smaller; retain original');
    return { outputFileObj: orig, outputNumber: 2, variables: args.variables };
  }
  log('Validated output; ' + (plan.trueHD ? 'TrueHD conversion bypasses size comparison' : 'size savings confirmed'));
  return { outputFileObj: out, outputNumber: 1, variables: args.variables };
}
module.exports = async args => validate(args);
