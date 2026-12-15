const fs = require('fs');

async function main() {
    const res = await fetch('https://news.topurl.cn/');
    const html = await res.text();
    const weather = html.match(/<div class="line weather"[^>]*>[\s\S]*?<\/div>/i);
    const links = html.match(/<a[^>]*target="_blank"[^>]*>[\s\S]*?<\/a>/gi);
    console.log('WEATHER:');
    console.log(weather ? weather[0].trim() : 'none');
    console.log('LINKS:');
    if (links) {
        links.slice(0, 12).forEach((l, i) => {
            console.log(`[${i+1}] ${l.trim()}`);
        });
    }
}
main();
