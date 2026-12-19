const fs = require('node:fs');
const path = require('node:path');
const { globSync } = require('glob');
const markdown = require('markdown-it')({ html: true });

const root = process.cwd();
const files = globSync(['README.md', 'docs/**/*.md'], { cwd: root, nodir: true });
const anchorsByFile = new Map();

function stripFencedCode(contents) {
  return contents.replace(/^(```|~~~)[\s\S]*?^\1.*$/gm, '');
}

function slugHeadings(contents) {
  const anchors = new Set();
  const occurrences = new Map();
  const tokens = markdown.parse(contents, {});
  for (let index = 0; index < tokens.length; index++) {
    if (tokens[index].type !== 'heading_open') continue;
    const headingText = tokens[index + 1].children
      .filter(token => token.type === 'text' || token.type === 'code_inline')
      .map(token => token.content)
      .join('');
    const base = headingText
      .toLowerCase()
      .replace(/[^\p{L}\p{M}\p{N}\p{Pc}\s-]/gu, '')
      .trim()
      .replace(/\s/g, '-');
    if (!base) continue;
    let count = occurrences.get(base) || 0;
    let slug = count === 0 ? base : `${base}-${count}`;
    while (anchors.has(slug)) {
      count++;
      slug = `${base}-${count}`;
    }
    anchors.add(slug);
    occurrences.set(base, count + 1);
  }
  for (const match of stripFencedCode(contents).matchAll(/<a\s+(?:name|id)=["']([^"']+)["']/gi)) anchors.add(match[1]);
  return anchors;
}

for (const file of files) anchorsByFile.set(file, slugHeadings(fs.readFileSync(path.join(root, file), 'utf8')));

const failures = [];
for (const file of files) {
  const contents = stripFencedCode(fs.readFileSync(path.join(root, file), 'utf8'));
  for (const match of contents.matchAll(/\[[^\]]*\]\(([^)]+)\)/g)) {
    const raw = match[1].trim().replace(/^<|>$/g, '');
    if (!raw.includes('#') || /^(?:https?:|mailto:|tel:)/i.test(raw)) continue;
    const [targetPart, encodedAnchor] = raw.split('#', 2);
    const target = targetPart ? path.normalize(path.join(path.dirname(file), decodeURI(targetPart))) : file;
    const anchor = decodeURIComponent(encodedAnchor || '').toLowerCase();
    if (!anchorsByFile.has(target)) failures.push(`${file}: missing anchor target file ${target}`);
    else if (anchor && !anchorsByFile.get(target).has(anchor)) failures.push(`${file}: missing #${anchor} in ${target}`);
  }
}

if (failures.length) {
  console.error(failures.join('\n'));
  process.exit(1);
}
console.log(`Validated anchors in ${files.length} Markdown files`);
