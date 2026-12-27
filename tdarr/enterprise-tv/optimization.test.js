'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const plan = require('./plan');
const validate = require('./validate');
const video = (codec='h264', bps=9_000_000) => ({index:0,codec_type:'video',codec_name:codec,bit_rate:bps});
const audio = (codec='truehd', index=1) => ({index,codec_type:'audio',codec_name:codec,channels:8,sample_rate:'48000',tags:{language:'eng'}});
const subtitle = {index:2,codec_type:'subtitle',codec_name:'ass',tags:{language:'jpn'}};
const file = (streams, resolution='1080p', size=1_000_000, duration=100) => ({
  _id:'/media/example.mkv',video_resolution:resolution,
  ffProbeData:{streams,format:{bit_rate:12_000_000,size,duration}},
});
function args(f, platform='darwin') {
  return {inputFileObj:f,originalLibraryFile:f,variables:{user:{}},userVariables:{global:{sonarrApiKey:'fixture-only'}},
    platform,workerType:'transcodegpu',jobLog:()=>{}};
}
const fakeProbe = async () => {};
test('Mac H264 + TrueHD, preserve subtitle',async()=>{
  const a=args(file([video(),audio(),subtitle]));
  assert.equal((await plan(a,fakeProbe)).outputNumber,1);
  const c=a.variables.ffmpegCommand;
  assert.deepEqual(c.overallInputArguments,['-hwaccel','videotoolbox']);
  assert.deepEqual(c.overallOuputArguments,['-q:v','65']);
  assert.deepEqual(c.streams[0].outputArgs,['-c:{outputIndex}','hevc_videotoolbox']);
  assert.deepEqual(c.streams[1].outputArgs,['-c:{outputIndex}','eac3','-b:{outputIndex}','640k','-ac:{outputIndex}','6','-ar:{outputIndex}','48000']);
  assert.deepEqual(c.streams[2].outputArgs,[]);
});
test('LCARS hardware encode',async()=>{
  const a=args(file([video(),audio('aac')]),'win32');
  await plan(a,fakeProbe);
  assert.deepEqual(a.variables.ffmpegCommand.overallInputArguments,['-hwaccel','d3d11va']);
  assert.equal(a.variables.ffmpegCommand.streams[0].outputArgs[1],'hevc_amf');
  assert.ok(a.variables.ffmpegCommand.overallOuputArguments.includes('26'));
});
test('VC-1 is eligible on both nodes, uses software decode and hardware HEVC encode',async()=>{
  for(const [platform,encoder] of [['darwin','hevc_videotoolbox'],['win32','hevc_amf']]){
    const a=args(file([video('vc1'),audio('ac3')]),platform);
    assert.equal((await plan(a,fakeProbe)).outputNumber,1);
    assert.deepEqual(a.variables.ffmpegCommand.overallInputArguments,[]);
    assert.deepEqual(a.variables.ffmpegCommand.streams[0].outputArgs,['-c:{outputIndex}',encoder]);
    assert.deepEqual(a.variables.ffmpegCommand.streams[1].outputArgs,[]);
  }
  assert.equal((await plan(args(file([video('vc1',7_000_000)])),fakeProbe)).outputNumber,2);
});
test('HEVC and non-1080p audio-only; no GPU requirement',async()=>{
  for(const f of [file([video('hevc'),audio()]),file([video(),audio()],'720p')]){
    const a=args(f,'linux'); a.workerType='transcodecpu';
    await plan(a,async()=>{throw Error('must not probe');});
    assert.deepEqual(a.variables.ffmpegCommand.streams[0].outputArgs,[]);
    assert.deepEqual(a.variables.ffmpegCommand.overallInputArguments,[]);
  }
});
test('threshold and already optimized: skip',async()=>{
  for(const f of [file([video('h264',7_000_000),audio('aac')]),file([video('hevc'),audio('aac')])]){
    assert.equal((await plan(args(f),fakeProbe)).outputNumber,2);
  }
});
test('bitrate fallback priority and unknown',()=>{
  const v=video('h264',0); v.tags={BPS:'8000000'};
  const f=file([v]);
  assert.equal(plan.bitrate(f,v).bps,8_000_000);
  delete v.tags;
  assert.equal(plan.bitrate(f,v).bps,12_000_000);
  f.ffProbeData.format={};
  assert.equal(plan.bitrate(f,v).bps,0);
});
test('unsupported video node and missing production key fail before execution',async()=>{
  await assert.rejects(plan(args(file([video()]),'linux'),fakeProbe),/Hardware HEVC/);
  const a=args(file([video()])); delete a.userVariables.global.sonarrApiKey;
  await assert.rejects(plan(a,fakeProbe),/sonarrApiKey/);
});
async function prepared(trueHD=true){
  const a=args(file([video(),audio(trueHD?'truehd':'aac'),subtitle]));
  await plan(a,fakeProbe);
  const ar=audio(trueHD?'eac3':'aac'); if(trueHD) ar.channels=6;
  a.inputFileObj=file([video('hevc'),ar,subtitle],'1080p',1_100_000);
  a.inputFileObj._id='/cache/example.mkv';
  return a;
}
test('TrueHD bypasses size gate, video-only larger output rejected',async()=>{
  assert.equal((await validate(await prepared())).outputNumber,1);
  const a=await prepared(false);
  const r=await validate(a);
  assert.equal(r.outputNumber,2); assert.equal(r.outputFileObj,a.originalLibraryFile);
});
test('validation fails bad duration, missing subtitle, remaining TrueHD',async()=>{
  const a=await prepared(); a.inputFileObj.ffProbeData.format.duration=90;
  await assert.rejects(validate(a),/duration/);
  const b=await prepared(); b.inputFileObj.ffProbeData.streams.pop();
  await assert.rejects(validate(b),/stream count/);
  const c=await prepared(); c.inputFileObj.ffProbeData.streams[1].codec_name='truehd';
  await assert.rejects(validate(c),/stream 1/);
});
test('generated flow is linear and test path is restricted',async()=>{
  const prod=require('./flow.json'), trial=require('./flow-test.json');
  assert.equal(prod.flowPlugins.length,9); assert.equal(trial.flowPlugins.length,6);
  assert.equal(trial.flowEdges.length,5);
  for (const flow of [prod,trial]) {
    const permissions=flow.flowPlugins.find(p=>p.pluginName==='setFilePermissions').inputsDB;
    assert.equal(permissions.ownerGroupSource,'unchanged');
    assert.equal(permissions.customPermissions,'660');
  }
  const Module=require('node:module');
  const m=new Module('test-plan'); m._compile(trial.flowPlugins[1].inputsDB.code,'test-plan.js');
  await assert.rejects(m.exports(args(file([video()])),fakeProbe),/restricted/);
  const a=args(file([video('hevc'),audio('aac')])); a.originalLibraryFile._id='W:/test/example.mkv';
  assert.equal((await m.exports(a,fakeProbe)).outputNumber,2);
});
