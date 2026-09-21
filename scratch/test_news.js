async function test() {
    try {
        const res = await fetch('https://news.topurl.cn/');
        console.log('Status:', res.status);
        console.log('CORS allow origin:', res.headers.get('access-control-allow-origin'));
        const text = await res.text();
        console.log('Length:', text.length);
        console.log('Sample text:', text.substring(0, 500));
        console.log('Weather matches:', text.indexOf('weather'));
        console.log('a tags with _blank:', text.indexOf('target="_blank"'));
    } catch (e) {
        console.error('Fetch error:', e);
    }
}
test();
