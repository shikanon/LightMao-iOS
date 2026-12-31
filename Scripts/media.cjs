// Local preview fixtures. No user documents, remote assets or microphone input.
const { execFileSync } = require('node:child_process');
const { existsSync, readFileSync } = require('node:fs');
const { join } = require('node:path');

function silence() {
  const samples = 16000 * 2 * 12;
  const wav = Buffer.alloc(44 + samples);
  wav.write('RIFF', 0);
  wav.writeUInt32LE(36 + samples, 4);
  wav.write('WAVEfmt ', 8);
  wav.writeUInt32LE(16, 16);
  wav.writeUInt16LE(1, 20);
  wav.writeUInt16LE(1, 22);
  wav.writeUInt32LE(16000, 24);
  wav.writeUInt32LE(32000, 28);
  wav.writeUInt16LE(2, 32);
  wav.writeUInt16LE(16, 34);
  wav.write('data', 36);
  wav.writeUInt32LE(samples, 40);
  return wav;
}

function page() {
  const body = '0.1 0.3 0.9 rg 28 200 240 12 re f\nBT /F1 24 Tf 28 140 Td (LightMao PDF) Tj ET\n';
  const objects = [
    '/Type /Catalog /Pages 2 0 R',
    '/Type /Pages /Kids [3 0 R] /Count 1',
    '/Type /Page /Parent 2 0 R /MediaBox [0 0 300 240] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R',
    '/Type /Font /Subtype /Type1 /BaseFont /Helvetica',
    '/Length ' + body.length,
  ];
  let pdf = '%PDF-1.4\n';
  const offsets = [];
  for (const [index, content] of objects.entries()) {
    offsets.push(pdf.length);
    pdf += (index + 1) + ' 0 obj\n<< ' + content + ' >>\n';
    if (index === 4) pdf += 'stream\n' + body + 'endstream\n';
    pdf += 'endobj\n';
  }
  const xref = pdf.length;
  pdf += 'xref\n0 6\n0000000000 65535 f \n';
  for (const offset of offsets) pdf += String(offset).padStart(10, '0') + ' 00000 n \n';
  pdf += 'trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n' + xref + '\n%%EOF\n';
  return Buffer.from(pdf);
}

module.exports = root => {
  const previews = new Map([
    ['预览/头像.png', readFileSync(join(__dirname, '../LightMao/Assets.xcassets/Assistant.imageset/assistant_coral.png'))],
    ['预览/文档.pdf', page()],
    ['预览/静音.wav', silence()],
  ]);
  const ffmpeg = join(root, 'dist/runtime/media/ffmpeg');
  if (existsSync(ffmpeg)) {
    const clip = execFileSync(ffmpeg, ['-v', 'error', '-nostdin', '-f', 'lavfi',
      '-i', 'color=c=royalblue:s=320x200:d=2:r=24', '-an', '-c:v', 'libx264',
      '-pix_fmt', 'yuv420p', '-movflags', 'frag_keyframe+empty_moov', '-f', 'mp4', 'pipe:1'],
      { timeout: 10000 });
    previews.set('预览/蓝色样片.mp4', clip);
  }
  return previews;
};
