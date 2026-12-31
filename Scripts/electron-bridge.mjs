#!/usr/bin/env node
// Launch the real Electron renderer and local agent against the desktop's
// isolated QA API. No saved account, system clipboard or paid provider is used.
import { createRequire } from 'node:module';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { mkdir, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';

const root = resolve(process.env.LIGHTMAO_DESKTOP || join(import.meta.dirname, '../../LightMao'));
const testDir = resolve(process.argv[2]);
const desktopRequire = createRequire(join(root, 'package.json'));
const { tsImport } = desktopRequire('tsx/esm/api');
const { _electron } = desktopRequire('playwright');
const sharp = desktopRequire('sharp');
const { createMockApi } = await tsImport(join(root, 'scripts/mock-model.ts'), import.meta.url);
const profile = join(testDir, 'profile');
await mkdir(profile, { recursive: true, mode: 0o700 });
const choice = { question: '测试项目要创建成哪种类型？', options: ['空文件夹', 'Python 项目', 'Web 项目'] };
const api = await createMockApi({ dataDir: testDir, demo: true }, undefined, choice);

let desktop, server, stopping = false;
async function close() {
  if (stopping) return;
  stopping = true;
  server?.close();
  server?.closeAllConnections();
  await desktop?.close().catch(() => {});
  api.app.server.closeAllConnections();
  await api.app.close();
}
process.once('SIGTERM', () => close().finally(() => process.exit()));
process.once('SIGINT', () => close().finally(() => process.exit()));

try {
  await api.app.listen({ host: '127.0.0.1', port: 0 });
  const env = Object.fromEntries(Object.entries(process.env).filter(([k]) =>
    !/^(ARK_|OSS_|DOUBAO_|LIGHTMAO_|WECHAT_PAY_|ELECTRON_RUN_AS_NODE$)/.test(k)));
  Object.assign(env, {
    LIGHTMAO_API_URL: 'http://127.0.0.1:' + api.app.server.address().port,
    LIGHTMAO_QA_PROFILE: profile,
    LIGHTMAO_USER_DATA_DIR: profile,
    LIGHTMAO_DATA_DIR: testDir,
    LIGHTMAO_VERIFICATION_ROOT: testDir,
  });
  desktop = await _electron.launch({
    executablePath: desktopRequire('electron'),
    cwd: root,
    args: ['scripts/qa-desktop-entry.cjs', '--lightmao-qa-hidden'],
    env,
  });
  const page = await desktop.firstWindow({ timeout: 90_000 });
  await page.getByRole('navigation', { name: '主导航' }).waitFor({ timeout: 60_000 });
  await desktop.evaluate(({ Menu }) => Menu.getApplicationMenu().getMenuItemById('settings').click());
  const status = () => page.evaluate(() => window.lightmaoDesktop.phone('status'));
  server = createServer(async (req, res) => {
    if (req.method !== 'POST' || req.headers.origin || !['/invitation', '/status', '/logout'].includes(req.url)) {
      res.writeHead(404); res.end(); return;
    }
    try {
      let result;
      if (req.url === '/invitation') {
        if ((await status()).address) {
          await page.getByRole('button', { name: '关闭连接', exact: true }).click();
        }
        await page.getByLabel('电脑网络地址').selectOption('127.0.0.1');
        await page.getByRole('button', { name: '开启配对', exact: true }).click();
        const image = page.getByRole('img', { name: '手机配对二维码' });
        await image.waitFor();
        const svg = await image.evaluate(el => new XMLSerializer().serializeToString(el));
        const png = await sharp(Buffer.from(svg), { density: 180 }).png().toBuffer();
        // Test the same QR that a user would see, without transferring the code as a string.
        result = { image: png.toString('base64') };
      } else if (req.url === '/logout') {
        await desktop.evaluate(({ Menu }) => Menu.getApplicationMenu().getMenuItemById('logout').click());
        await page.waitForFunction(async () => !(await window.lightmaoDesktop.phone('status')).address);
        result = { paired: false };
      } else {
        result = { paired: (await status()).paired === true };
      }
      res.writeHead(200, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
      res.end(JSON.stringify(result));
    } catch (error) {
      console.error(error.message);
      res.writeHead(500); res.end();
    }
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  await writeFile(join(testDir, 'port'), String(server.address().port), { mode: 0o600 });
  console.log('Isolated Electron desktop ready.');
} catch (error) {
  console.error(error);
  await close();
  process.exitCode = 1;
}
