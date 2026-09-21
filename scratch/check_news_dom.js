const fs = require('fs');

async function checkStructure() {
    const res = await fetch('https://news.topurl.cn/');
    const html = await res.text();
    // Use regex to see what weather and news links look like
    const weatherMatches = html.match(/<div[^>]*class="[^"]*weather[^"]*"[^>]*>[\s\S]*?<\/div>/gi);
    console.log('Weather blocks found:', weatherMatches ? weatherMatches.length : 0);
    if (weatherMatches) {
        console.log('Weather block sample:', weatherMatches[0]);
    }

    const blankLinks = html.match(/<a[^>]*target="_blank"[^>]*>[\s\S]*?<\/a>/gi);
    console.log('blank links count:', blankLinks ? blankLinks.length : 0);
    if (blankLinks) {
        console.log('First 5 blank links:');
        blankLinks.slice(0, 5).forEach((l, idx) => console.log(idx + 1, l.replace(/<[^>]+>/g, '').trim()));
    }
}
checkStructure();
