async function testAPIs() {
    const apis = [
        'https://api.vvhan.com/api/60s?type=json',
        'https://m.weibo.cn/api/container/getIndex?containerid=106003type%3D25%26t%3D10%26disable_hot%3D1%26filter_type%3Drealtimehot',
        'https://news-at.zhihu.com/api/4/news/latest'
    ];
    for (const url of apis) {
        try {
            const res = await fetch(url);
            console.log('API:', url, 'Status:', res.status, 'CORS:', res.headers.get('access-control-allow-origin'));
            const data = await res.json();
            console.log('Success sample:', JSON.stringify(data).substring(0, 150));
        } catch (e) {
            console.log('Failed:', url, e.message);
        }
    }
}
testAPIs();
