// Writes an AltStore source (https://faq.altstore.io/developers/make-a-source) for the IPA built by
// tools/build-ipa.sh. Usage:
//   node tools/altstore-source.mjs <download URL of the IPA> <output.json>
// The repository (owner/name) comes from GITHUB_REPOSITORY, else from the git remote "origin".
import { execSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';

const [downloadURL, output] = process.argv.slice(2);
if (!downloadURL || !output) {
  console.error('Usage: node tools/altstore-source.mjs <IPA download URL> <output.json>');
  process.exit(64);
}

const repository =
  process.env.GITHUB_REPOSITORY ??
  execSync('git remote get-url origin', { encoding: 'utf8' })
    .trim()
    .replace(/^.*github\.com[:/]/, '')
    .replace(/\.git$/, '');
const [owner] = repository.split('/');
const app = JSON.parse(readFileSync('build/ios/app-info.json', 'utf8'));
const raw = `https://raw.githubusercontent.com/${repository}/main`;

const source = {
  name: `Open Mailbox (${owner})`,
  identifier: `io.github.${owner.toLowerCase()}.openmailbox.source`,
  sourceURL: `https://github.com/${repository}/releases/latest/download/altstore-source.json`,
  website: `https://github.com/${repository}`,
  iconURL: `${raw}/.github/assets/logo.png`,
  apps: [
    {
      name: 'Open Mailbox',
      bundleIdentifier: app.bundleIdentifier,
      developerName: owner,
      subtitle: 'An open source mail client with no server in between.',
      localizedDescription:
        `A build of ${repository}, a fork of Open Mailbox by Soluce Technologies: IMAP and SMTP straight between ` +
        'the phone and your mail providers, with folders behind More, pinned conversations, blocked senders, ' +
        'accounts kept out of All Inboxes and messages downloaded in advance.',
      iconURL: `${raw}/assets/icon.png`,
      tintColor: '109be6',
      category: 'utilities',
      versions: [
        {
          version: app.version,
          buildVersion: app.buildVersion,
          date: new Date().toISOString(),
          localizedDescription: `Built from ${process.env.GITHUB_SHA?.slice(0, 7) ?? execSync('git rev-parse --short HEAD', { encoding: 'utf8' }).trim()}.`,
          downloadURL,
          size: app.size,
          minOSVersion: app.minOSVersion,
        },
      ],
      appPermissions: { entitlements: [], privacy: {} },
    },
  ],
  news: [],
};

writeFileSync(output, `${JSON.stringify(source, null, 2)}\n`);
console.log(`Wrote ${output}`);
