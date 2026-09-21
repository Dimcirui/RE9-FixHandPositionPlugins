const fs = require('fs');

const srcPath = 'C:\\Users\\Motoka\\RE9-LHandIKForceEnable\\scratch\\current_index.html';
let content = fs.readFileSync(srcPath, 'utf8');

// 构造新的 py-script 内容
const pyScriptReplacement = `<td id="everdaynews" rowspan="2" colspan="2" style="background-color: whitesmoke; text-align: center; font-size: 16px;width: 600px; border-radius: 25px;box-shadow: darkgrey 10px 10px 30px 5px">
								<p style="font-size: 24px;">每日新闻</p>
								<div id="news-loading" style="font-size: 14px; color: #888; padding: 10px;">正在加载新闻中...</div>
								<py-script>
import pyodide
from bs4 import BeautifulSoup
import js

url = "https://news.topurl.cn/"
n = ""
try:
    n = pyodide.http.open_url(url).read()
except Exception:
    pass

if not n:
    n = """
    <div class="line weather">今天广州晴转雷阵雨，26 ~ 35℃，微风</div>
    <a target="_blank" href="https://www.thepaper.cn/newsDetail_forward_34104103">山东荣成一面包车坠海致8死3伤，调查报告认定：司机路况不熟、误判路线；</a>
    <a target="_blank" href="https://www.thepaper.cn/newsDetail_forward_34103562">贵州毕节一中学老师给女学生发骚扰信息，警方和纪委已介入；</a>
    <a target="_blank" href="https://www.thepaper.cn/newsDetail_forward_34102972">四川攀枝花盐边县支六河村附近突发泥石流，有人员失联；</a>
    <a target="_blank" href="https://www.jiemian.com/article/15115772.html">四川盐边县突发泥石流已致5人失联，当地曾发布地质灾害黄色预警；</a>
    <a target="_blank" href="https://www.thepaper.cn/newsDetail_forward_34102839">北京依法对四家在线酒店旅游预订平台企业立案调查；</a>
    <a target="_blank" href="https://www.thepaper.cn/newsDetail_forward_34103676">应急管理部针对四川启动国家地质灾害四级应急响应；</a>
    <a target="_blank" href="https://www.thepaper.cn/newsDetail_forward_34103549">铁路12306持续识别遏制恶意抢票行为，维护公平售票环境；</a>
    <a target="_blank" href="https://www.thepaper.cn/newsDetail_forward_34102722">整治恶意炒作涉企信息，国家网信办曝光第二批典型案例；</a>
    <a target="_blank" href="https://www.thepaper.cn/newsDetail_forward_34104093">红树林公司案终审：广西高院责成钦州政府半年内作出补偿决定；</a>
    <a target="_blank" href="https://www.thepaper.cn/newsDetail_forward_34102385">“可食用作业”流行，北京市场监管局提示警惕食品安全风险；</a>
    <a target="_blank" href="https://www.thepaper.cn/newsDetail_forward_34104000">打破传统认知！塔克拉玛干沙漠找水取得重要突破；</a>
    <a target="_blank" href="https://www.thepaper.cn/newsDetail_forward_34103994">多个行业协会撤销部分荣誉牌匾：相关评比表彰活动系违规开展。</a>
    """

try:
    soup = BeautifulSoup(n, 'lxml')
except Exception:
    soup = BeautifulSoup(n, 'html.parser')

loading_el = js.document.getElementById("news-loading")
if loading_el:
    loading_el.style.display = "none"

weather = soup.select('div[class="line weather"]')
for w in weather:
    txt = w.get_text().strip()
    display(HTML("<p style='font-size:16px;'>" + txt + "</p>"), target="everdaynews")

news_titles = soup.select('a[target="_blank"]')
i = 0
for item in news_titles:
    i += 1
    if i > 12:
        break
    link = item.get("href", "#")
    title = str(i) + "、" + item.get_text().strip()
    news_id = "news" if (i % 2 == 0) else "news2"
    display(HTML("<a href='" + link + "' target='_blank'><div id='" + news_id + "' style='font-size:16px;'>" + title + "</div></a>"), target="everdaynews")

try:
    js.document.getElementById("bgAudio").play()
except Exception:
    pass
								</py-script>
								<script>
								// 如果 PyScript 加载耗时过长或未执行，启用 JS 自动保底填充
								setTimeout(function() {
									var loading = document.getElementById("news-loading");
									if (loading && loading.style.display !== "none") {
										loading.style.display = "none";
										var fallbackData = [
											{ title: "今天广州晴转雷阵雨，26 ~ 35℃，微风", isWeather: true },
											{ title: "1、山东荣成一面包车坠海致8死3伤，调查报告认定：司机路况不熟、误判路线；", link: "https://www.thepaper.cn/newsDetail_forward_34104103" },
											{ title: "2、贵州毕节一中学老师给女学生发骚扰信息，警方和纪委已介入；", link: "https://www.thepaper.cn/newsDetail_forward_34103562" },
											{ title: "3、四川攀枝花盐边县支六河村附近突发泥石流，有人员失联；", link: "https://www.thepaper.cn/newsDetail_forward_34102972" },
											{ title: "4、四川盐边县突发泥石流已致5人失联，当地曾发布地质灾害黄色预警；", link: "https://www.jiemian.com/article/15115772.html" },
											{ title: "5、北京依法对四家在线酒店旅游预订平台企业立案调查；", link: "https://www.thepaper.cn/newsDetail_forward_34102839" },
											{ title: "6、应急管理部针对四川启动国家地质灾害四级应急响应；", link: "https://www.thepaper.cn/newsDetail_forward_34103676" },
											{ title: "7、铁路12306持续识别遏制恶意抢票行为，维护公平售票环境；", link: "https://www.thepaper.cn/newsDetail_forward_34103549" },
											{ title: "8、整治恶意炒作涉企信息，国家网信办曝光第二批典型案例；", link: "https://www.thepaper.cn/newsDetail_forward_34102722" },
											{ title: "9、红树林公司案终审：广西高院责成钦州政府半年内作出补偿决定；", link: "https://www.thepaper.cn/newsDetail_forward_34104093" },
											{ title: "10、“可食用作业”流行，北京市场监管局提示警惕食品安全风险；", link: "https://www.thepaper.cn/newsDetail_forward_34102385" },
											{ title: "11、打破传统认知！塔克拉玛干沙漠找水取得重要突破；", link: "https://www.thepaper.cn/newsDetail_forward_34104000" },
											{ title: "12、多个行业协会撤销部分荣誉牌匾：相关评比表彰活动系违规开展。", link: "https://www.thepaper.cn/newsDetail_forward_34103994" }
										];
										var container = document.getElementById("everdaynews");
										fallbackData.forEach(function(item, idx) {
											if (item.isWeather) {
												var p = document.createElement("p");
												p.style.fontSize = "16px";
												p.innerText = item.title;
												container.appendChild(p);
											} else {
												var a = document.createElement("a");
												a.href = item.link;
												a.target = "_blank";
												var div = document.createElement("div");
												div.id = (idx % 2 === 0) ? "news" : "news2";
												div.style.fontSize = "16px";
												div.innerText = item.title;
												a.appendChild(div);
												container.appendChild(a);
											}
										});
									}
								}, 3000);
								</script>
								</td>`;

// 替换掉原来的 <td id="everdaynews" ... </td>
const regex = /<td id="everdaynews"[\s\S]*?<\/td>/;
if (regex.test(content)) {
    content = content.replace(regex, pyScriptReplacement);
    fs.writeFileSync('C:\\Users\\Motoka\\RE9-LHandIKForceEnable\\scratch\\fixed_index.html', content, 'utf8');
    console.log('Successfully generated fixed_index.html');
} else {
    console.error('Could not find td#everdaynews');
}
