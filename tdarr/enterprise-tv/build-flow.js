'use strict';
const fs = require('node:fs');
const path = require('node:path');
const read = name => fs.readFileSync(path.join(__dirname, name), 'utf8');
const name = 'Enterprise TV Library Optimization';
const key = '{{{args.userVariables.global.sonarrApiKey}}}';
const sonarr = { arr: 'sonarr', arr_host: 'http://192.168.51.15:8989', arr_api_key: key };
function build(test) {
  const flowPlugins = [], flowEdges = [];
  function node(name, pluginName, inputsDB = {}, version = '1.0.0') {
    const id = 'node' + String(flowPlugins.length + 1).padStart(5, '0');
    flowPlugins.push({ name, sourceRepo: 'Community', pluginName, version, id, position: { x: 0, y: flowPlugins.length * 100 }, inputsDB });
    return id;
  }
  const edge = (source, target, output = '1') => flowEdges.push({ source, sourceHandle: output, target, targetHandle: null, id: source + '-' + output + '-' + target });
  const nodes = [
    node('Input File', 'inputFile'),
    node('Enterprise: Plan conversion', 'customFunction', { code: read('plan.js').replace('const TEST_ONLY = false;', 'const TEST_ONLY = ' + test + ';') }),
    node('FFmpeg Command: Execute', 'ffmpegCommandExecute'),
    node('Enterprise: Validate output', 'customFunction', { code: read('validate.js') }),
    node('Replace Original File', 'replaceOriginalFile'),
    node('Set File Permissions', 'setFilePermissions', { fileToUpdate: 'workingFile', permissionSource: 'custom', customPermissions: '660', ownerGroupSource: 'originalFile', customUser: '', customGroup: '' }),
  ];
  if (!test) nodes.push(
    node('Sonarr: Refresh', 'notifyRadarrOrSonarr', { ...sonarr, unmonitor_after_refresh: 'false' }, '3.0.0'),
    node('Sonarr: Apply naming policy', 'applyRadarrOrSonarrNamingPolicy', sonarr),
    node('Sonarr: Refresh and unmonitor', 'notifyRadarrOrSonarr', { ...sonarr, unmonitor_after_refresh: 'true' }, '3.0.0'),
  );
  for (let i = 1; i < nodes.length; i++) edge(nodes[i-1], nodes[i]);
  return { name: name + (test ? ' - TEST' : ''), description: test ? 'Restricted to copied media in work/test; no Sonarr calls.' : 'Code-driven HEVC and TrueHD optimization for DBI-CJMBP and LCARS.', tags: '', flowPlugins, flowEdges };
}
for (const test of [false, true]) fs.writeFileSync(path.join(__dirname, test ? 'flow-test.json' : 'flow.json'), JSON.stringify(build(test), null, 2) + '\n');
