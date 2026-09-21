async function testProxy() {
    const proxies = [
        'https://api.allorigins.win/raw?url=' + encodeURIComponent('https://news.topurl.cn/'),
        'https://corsproxy.io/?' + encodeURIComponent('https://news.topurl.cn/')
    ];
    for (const p of proxies) {
        try {
            console.log('Testing proxy:', p);
            const res = await fetch(p);
            console.log('Status:', res.status);
            const text = await res.text();
            console.log('Length:', text.length, 'Has weather:', text.includes('weather'));
        } catch (e) {
            console.error('Failed:', e.message);
        }
    }
}
testProxy();
