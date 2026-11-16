import { lateHost } from './late-host.mjs';
const l = lateHost(process.argv[2]);
const [o, t] = l.contractIdx();
process.stdout.write(o + ' ' + t + '\n');
