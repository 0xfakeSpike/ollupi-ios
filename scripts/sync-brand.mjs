// Export the desktop Dusk originals into an iOS asset catalog. Only needed
// when the artwork changes. Normal builds use the committed exports.
import { execFileSync } from 'node:child_process'
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const repo = fileURLToPath(new URL('../', import.meta.url))
const desktop = resolve(repo, '../ollupi-desktop')
const brand = join(desktop, 'assets/brand')
const catalog = join(repo, 'Ollupi/Ollupi/Assets.xcassets')
const chrome = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
const art = readFileSync(join(desktop, 'apps/desktop/src/renderer/src/views/common/wolfArt.ts'), 'utf8')
const read = file => readFileSync(join(brand, file), 'utf8')
const graphic = key => art.split('export const ' + key + ' = `')[1].split('`')[0]
const svg = (box, body) => '<svg xmlns="http://www.w3.org/2000/svg" viewBox="' + box + '">' + body + '</svg>'
const dark = { appearances: [{ appearance: 'luminosity', value: 'dark' }] }
function contents(dir, data) {
  mkdirSync(dir, {recursive: true})
  writeFileSync(join(dir, 'Contents.json'), JSON.stringify({...data, info: {author: 'xcode', version: 1}}, null, 2) + '\n')
}
contents(catalog, {})
const jobs = []
function image(name, width, height, light, night) {
  const dir = join(catalog, name + '.imageset')
  const images = [light, night].filter(Boolean).map((source, i) => {
    const filename = name + (i ? '-dark' : '') + '.png'
    jobs.push({file: join(dir, filename), width, height, source})
    return {idiom: 'universal', filename, scale: '1x', ...(i ? dark : {})}
  })
  contents(dir, {images})
}
const emblem = join(catalog, 'DuskEmblem.imageset')
contents(emblem, {images:[{filename:'mark-dusk.png', idiom:'universal', scale:'1x'}]})
copyFileSync(join(brand, 'png/mark-dusk-1024.png'), join(emblem, 'mark-dusk.png'))
const wordmark = join(catalog,'Wordmark.imageset')
contents(wordmark, {images:[{filename:'wordmark.svg',idiom:'universal'}], properties:{'preserves-vector-representation':true,'template-rendering-intent':'template'}})
copyFileSync(join(brand,'wordmark.svg'), join(wordmark,'wordmark.svg'))

// iOS masks the square itself. Export the full 824-unit scene without
// the macOS drop shadow, transparent margin or rounded clipping layer.
const iconDir = join(catalog, 'AppIcon.appiconset')
contents(iconDir, {images:[{idiom:'universal',platform:'ios',size:'1024x1024',filename:'AppIcon.png'}]})
const icon = read('app-icon-dusk.svg')
const defs = icon.slice(icon.indexOf('<defs>'), icon.indexOf('<clipPath id="oid-sq">'))
const layers = icon.slice(icon.indexOf('<g filter="url(#oid-grain)">'), icon.lastIndexOf('</g></svg>'))
if (!defs || !layers || !layers.includes('oid-sky')) throw Error('Check the desktop Dusk icon layout')
jobs.push({file:join(iconDir,'AppIcon.png'),width:1024,height:1024,opaque:true,
  source:svg('100 100 824 824', defs + '</defs>' + layers)})
image('Horizon',1260,360,svg('0 0 420 120',graphic('HORIZON')))
image('Dragonfly',240,210,svg('-40 -30 80 70',graphic('DRAGONFLY')))
image('Paper',180,180,readFileSync(join(desktop,'packages/ui/src/dusk-paper.svg'),'utf8'))
for (const pose of ['listen','rest','sniff']) {
  const paths = read('poses/wolf-' + pose + '.svg').replace(/^<svg[^>]*>/,'').split('</svg>')[0]
  const figure = (ink,cut) => svg('-14 -12 128 128', '<g fill="' + ink + '" style="--cut:' + cut + '">' + paths + '</g>' + graphic('POSE_GRASS'))
  image('Wolf-' + pose,384,384,figure('#3d3768','#fbf9f6'),figure('#d6ccf6','#1b1925'))
}

const temp = mkdtempSync(join(tmpdir(), 'dusk-'))
try {
  const page = join(temp,'assets.html')
  const rows = jobs.map(({width,height,opaque,source}) => {
    const xml = source.replace(/<svg[^>]*>/, tag => tag.replace(/ (width|height)="[^"]+"/g, '').slice(0,-1) + ' width="'+width+'" height="'+height+'">')
    return '<img data-opaque="'+!!opaque+'" src="data:image/svg+xml;base64,'+Buffer.from(xml).toString('base64')+'">'
  })
  writeFileSync(page, '<!doctype html><body>'+rows.join('')+`<script>
    onload = () => {
      const data = Array.from(document.images, img => {
        const canvas = document.createElement('canvas')
        canvas.width = img.naturalWidth
        canvas.height = img.naturalHeight
        const g = canvas.getContext('2d',{alpha:img.dataset.opaque !== 'true'})
        g.drawImage(img,0,0)
        return canvas.toDataURL('image/png').split(',')[1]
      })
      document.body.textContent = JSON.stringify(data)
    }
  </script>`)
  const result = execFileSync(chrome,['--headless=new','--disable-gpu','--no-first-run','--user-data-dir='+join(temp,'profile'),'--dump-dom',pathToFileURL(page).href],{encoding:'utf8',maxBuffer:16*1024*1024,stdio:['ignore','pipe','pipe']})
  const data = JSON.parse(result.split('<body>')[1].split('</body>')[0])
  for (const [i,job] of jobs.entries()) {
    const png = Buffer.from(data[i], 'base64')
    if (png.readUInt32BE(16) !== job.width || png.readUInt32BE(20) !== job.height) throw Error(job.file)
    writeFileSync(job.file, png)
  }
} finally {
  rmSync(temp,{recursive:true,force:true,maxRetries:3})
}

// Chromium stores a fourth channel even on opaque canvases. Encode the
// iOS app icon in RGB without the unused alpha channel.
execFileSync('swift', ['-e', `
import CoreGraphics
import ImageIO
import Foundation
let file = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let original = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(file, nil)!, 0, nil)!
let rgb = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
rgb.draw(original, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
let png = CGImageDestinationCreateWithURL(file, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(png, rgb.makeImage()!, nil)
precondition(CGImageDestinationFinalize(png))
`, join(iconDir,'AppIcon.png')])
