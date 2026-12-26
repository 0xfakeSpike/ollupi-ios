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
const read = file => readFileSync(join(brand, file), 'utf8')
function contents(dir, data) {
  mkdirSync(dir, {recursive: true})
  writeFileSync(join(dir, 'Contents.json'), JSON.stringify({...data, info: {author: 'xcode', version: 1}}, null, 2) + '\n')
}
contents(catalog, {})
const emblem = join(catalog, 'DuskEmblem.imageset')
contents(emblem, {images:[{filename:'mark-dusk.png', idiom:'universal', scale:'1x'}]})
const mark = join(brand, 'png/mark-dusk-1024.png')
copyFileSync(mark, join(emblem, 'mark-dusk.png'))

// Tab bars use the image's intrinsic point size. Keep the full-color emblem at 30 pt.
const tab = join(catalog, 'DuskTab.imageset')
mkdirSync(tab, {recursive: true})
const images = []
for (const scale of [1, 2, 3]) {
  const filename = `mark-dusk@${scale}x.png`
  execFileSync('sips', ['-Z', String(30 * scale), mark, '--out', join(tab, filename)])
  images.push({idiom: 'universal', scale: `${scale}x`, filename})
}
contents(tab, {images, properties: {'template-rendering-intent': 'original'}})

const wordmark = join(catalog,'Wordmark.imageset')
contents(wordmark, {images:[{filename:'wordmark.svg',idiom:'universal'}], properties:{'preserves-vector-representation':true,'template-rendering-intent':'template'}})
copyFileSync(join(brand,'wordmark.svg'), join(wordmark,'wordmark.svg'))

// iOS masks the full-bleed export of the same drawing used on macOS.
const iconDir = join(catalog, 'AppIcon.appiconset')
contents(iconDir, {images:[
  {idiom:'universal',platform:'ios',size:'1024x1024',filename:'AppIcon.png'},
  {appearances:[{appearance:'luminosity',value:'dark'}],idiom:'universal',platform:'ios',size:'1024x1024',filename:'AppIcon-Dark.png'},
  {appearances:[{appearance:'luminosity',value:'tinted'}],idiom:'universal',platform:'ios',size:'1024x1024',filename:'AppIcon-Tinted.png'},
]})
const jobs = [
  {file: join(iconDir, 'AppIcon.png'), source: read('app-icon-dusk-square.svg')},
  {file: join(iconDir, 'AppIcon-Dark.png'), source: read('app-icon-dusk-dark-square.svg')},
  {file: join(iconDir, 'AppIcon-Tinted.png'), source: read('app-icon-dusk-tinted-square.svg')},
]

const temp = mkdtempSync(join(tmpdir(), 'dusk-'))
try {
  const page = join(temp,'assets.html')
  const rows = jobs.map(({source}) => {
    const xml = source.replace(/<svg[^>]*>/, tag => tag.replace(/ (width|height)="[^"]+"/g, '').slice(0,-1) + ' width="1024" height="1024">')
    return '<img src="data:image/svg+xml;base64,'+Buffer.from(xml).toString('base64')+'">'
  })
  writeFileSync(page, '<!doctype html><body>'+rows.join('')+`<script>
    onload = () => {
      const data = Array.from(document.images, img => {
        const canvas = document.createElement('canvas')
        canvas.width = img.naturalWidth
        canvas.height = img.naturalHeight
        const g = canvas.getContext('2d',{alpha:false})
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
    if (png.readUInt32BE(16) !== 1024 || png.readUInt32BE(20) !== 1024) throw Error(job.file)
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
for path in CommandLine.arguments.dropFirst() {
    let file = URL(fileURLWithPath: path) as CFURL
    let original = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(file, nil)!, 0, nil)!
    let rgb = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    rgb.draw(original, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
    let png = CGImageDestinationCreateWithURL(file, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(png, rgb.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(png))
}
`, ...jobs.map(job => job.file)])
