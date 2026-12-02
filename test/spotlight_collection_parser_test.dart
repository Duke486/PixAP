import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pixez/page/soup/soup_store.dart';

void main() {
  test('parses Pixivision collection article DOM with headings, intro divs/p, and header-only tags', () {
    const sampleHtml = '''
<!doctype html>
<html>
<head>
  <meta property="og:image" content="https://i.pximg.net/cover/12288.jpg" />
</head>
<body>
<article class="am__article-body-container">
  <header class="am__header">
    <div class="am__sub-info">
      <div class="am__categoty-pr"><span class="_category-label large spotlight">插画</span></div>
      <time class="_date am__sub-info__date" datetime="2026-11-30">2026.11.30</time>
    </div>
    <h1 class="am__title">迎冬之时不容错过的特辑♡ -2026年11月pixivision热门特辑 -</h1>
    <ul class="am__header-tags _tag-list">
      <li class="tls__list-item-container"><a href="https://www.pixivision.net/zh/t/1390" class="tls__list-item">月度人气文章</a></li>
    </ul>
  </header>
  <div class="am__body">
    <div class="_feature-article-body">
      <div class="article-item _feature-article-body__paragraph">
        <div class="fab__paragraph _medium-editor-text">
          <div>街头的灯饰陆续亮起，年末的气氛越来越浓厚了。</div>
          <p><br /></p>
          <div>本月的pixivision中，流露出各种情绪的「脸红」插画特辑受到了关注！</div>
          <p>这次我们整理了11月备受全球读者关注的pixivision热门文章。</p>
          <div>究竟有哪些文章深受喜爱呢？快来看看吧。</div>
        </div>
      </div>
      <div class="article-item _feature-article-body__heading"><h3>日语热门特辑</h3></div>
      <div class="article-item _feature-article-body__article_card">
        <article class="_article-card spotlight">
          <div class="arc__thumbnail-container">
            <a href="https://www.pixivision.net/zh/a/11748">
              <div class="_thumbnail" style="background-image:  url(https://i.pximg.net/c/1200x630/143009112_p0.png)"></div>
            </a>
            <span class="arc__thumbnail-label _category-label large spotlight">插画</span>
          </div>
          <div class="arc__title-container">
            <h2 class="arc__title"><a href="https://www.pixivision.net/zh/a/11748">藏不住的真心话♡ - 脸红插画特辑 -</a></h2>
          </div>
          <div class="arc__footer-container">
            <ul class="_tag-list">
              <li class="tls__list-item-container"><a href="https://www.pixivision.net/zh/t/41"><div class="tls__list-item small">表情</div></a></li>
              <li class="tls__list-item-container"><a href="https://www.pixivision.net/zh/t/918"><div class="tls__list-item small">脸红</div></a></li>
            </ul>
            <div class="arc__footer-date-pr"><time class="_date small light-gray" datetime="2026-11-09">2026.11.09</time></div>
          </div>
        </article>
      </div>
      <div class="article-item _feature-article-body__heading"><h3>简体中文热门特辑</h3></div>
      <div class="article-item _feature-article-body__article_card">
        <article class="_article-card spotlight">
          <div class="arc__thumbnail-container">
            <a href="/zh/a/11919">
              <div class="_thumbnail" style="background-image: url('https://i.pximg.net/c/1200x630/150394806_p0.jpg')"></div>
            </a>
            <span class="arc__thumbnail-label _category-label large spotlight">插画</span>
          </div>
          <div class="arc__title-container">
            <h2 class="arc__title"><a href="/zh/a/11919">宛如阳光般耀眼 - 黄色主题插画特辑 -</a></h2>
          </div>
          <div class="arc__footer-container">
            <ul class="_tag-list">
              <li class="tls__list-item-container"><a href="/zh/t/303"><div class="tls__list-item small">色彩系列</div></a></li>
            </ul>
            <div class="arc__footer-date-pr"><time class="_date small light-gray" datetime="2026-11-07">2026.11.07</time></div>
          </div>
        </article>
      </div>
    </div>
  </div>
</article>
</body>
</html>
''';

    final store = SoupStore();
    store.parseArticleHtml(
      sampleHtml,
      url: 'https://www.pixivision.net/zh/a/12288',
    );

    expect(store.amWorks, isEmpty);
    expect(store.isInterview, isFalse);
    expect(store.interviewBlocks, isEmpty);
    expect(store.articleTitle, '迎冬之时不容错过的特辑♡ -2026年11月pixivision热门特辑 -');
    expect(store.articleCategory, '插画');
    expect(store.articlePublishDate, '2026-11-30');
    expect(store.articleCoverUrl, 'https://i.pximg.net/cover/12288.jpg');
    expect(store.articleTags, ['月度人气文章']);
    expect(store.description, contains('街头的灯饰陆续亮起'));
    expect(store.description, contains('本月的pixivision中'));
    expect(store.description, contains('这次我们整理了11月'));
    expect(store.description, contains('究竟有哪些文章深受喜爱呢'));

    expect(store.collectionArticles.length, 2);
    expect(store.collectionArticles[0].id, 11748);
    expect(store.collectionArticles[0].sectionHeading, '日语热门特辑');
    expect(
      store.collectionArticles[0].thumbnail,
      'https://i.pximg.net/c/1200x630/143009112_p0.png',
    );
    expect(store.collectionArticles[0].tags, ['表情', '脸红']);

    expect(store.collectionArticles[1].id, 11919);
    expect(store.collectionArticles[1].articleUrl, 'https://www.pixivision.net/zh/a/11919');
    expect(store.collectionArticles[1].sectionHeading, '简体中文热门特辑');
    expect(
      store.collectionArticles[1].thumbnail,
      'https://i.pximg.net/c/1200x630/150394806_p0.jpg',
    );
  });

  test('parses real cached pixivision_12288.html when available', () {
    final file = File('/tmp/pixivision_12288.html');
    if (!file.existsSync()) return;
    final store = SoupStore();
    store.parseArticleHtml(
      file.readAsStringSync(),
      url: 'https://www.pixivision.net/zh/a/12288',
    );
    expect(store.amWorks, isEmpty);
    expect(store.isInterview, isFalse);
    expect(store.interviewBlocks, isEmpty);
    expect(store.articleTags, ['月度人气文章']);
    expect(store.collectionArticles.length, 17);
    expect(store.collectionArticles.every((e) => e.id > 0 && e.thumbnail.isNotEmpty), isTrue);
    expect(store.collectionArticles.first.sectionHeading, '日语热门特辑');
    expect(store.description, contains('街头的灯饰陆续亮起'));
  });

  test('parses Pixivision interview DOM with all block types in exact order', () {
    const interviewHtml = '''
<!doctype html>
<html>
<head>
  <meta property="og:image" content="https://embed.pixiv.net/pixivision/zh/a/99001/ogimage.jpg" />
</head>
<body>
<article class="am__article-body-container">
  <header class="am__header">
    <div class="am__sub-info">
      <div class="am__categoty-pr"><span class="_category-label large inspiration">专访</span></div>
      <time class="_date am__sub-info__date" datetime="2026-11-20">2026.11.20</time>
    </div>
    <h1 class="am__title">揭秘插画创作过程！ - 示例画师专访 -</h1>
    <ul class="am__header-tags _tag-list">
      <li class="tls__list-item-container"><a href="/zh/t/1" class="tls__list-item">专访</a></li>
      <li class="tls__list-item-container"><a href="/zh/t/2" class="tls__list-item">插画创作</a></li>
    </ul>
  </header>
  <div class="am__body">
    <div class="_feature-article-body">
      <div class="article-item _feature-article-body__article_thumbnail">
        <img class="aie__image" src="https://embed.pixiv.net/pixivision/zh/a/99001/ogimage.jpg" />
      </div>
      <div class="article-item _feature-article-body__paragraph">
        <div class="fab__paragraph _medium-editor-text">
          <p>这是专访开篇导语第一段。</p>
          <p><br /></p>
          <div>这是专访开篇导语第二段。</div>
        </div>
      </div>
      <div class="article-item _feature-article-body__table_of_contents">
        <details open><summary>目录</summary><ul><li><a href="#s1">第一节</a></li></ul></details>
      </div>
      <div class="article-item _feature-article-body__profile">
        <div class="making-body">
          <div class="making-profile">
            <div class="profile-wrapper">
              <img src="https://i.pximg.net/imgaz/upload/profile.png" alt="DemoArtist">
              <div class="profile-contents">
                <ul>
                  <li>DemoArtist</li>
                  <li class="_medium-editor-text">
                    <p>来自东京的插画师。</p>
                    <p>擅长鲜艳配色与角色插画。</p>
                  </li>
                  <li>
                    <div align="left">
                      <a href="https://www.pixiv.net/users/424242?utm_source=pixivision">pixiv</a><br>
                      <a href="https://x.com/demoartist">X</a>
                    </div>
                  </li>
                </ul>
              </div>
            </div>
          </div>
        </div>
      </div>
      <div class="article-item _feature-article-body__heading" id="s1"><h3>创作契机与代表作</h3></div>
      <div class="article-item _feature-article-body__question">
        <div class="fab__paragraph _medium-editor-text question"><p>──&nbsp;麻烦先做个自我介绍吧。</p></div>
      </div>
      <div class="article-item _feature-article-body__answer">
        <div class="answer fab__paragraph">
          <img src="https://i.pximg.net/imgaz/upload/profile.png" alt="" class="half left" width="90px">
          <div class="answer-text _medium-editor-text">
            <p>大家好，我是 DemoArtist！</p>
            <p><b><br /></b></p>
            <p>我最喜欢描绘充满故事感的场景。</p>
          </div>
        </div>
      </div>
      <div class="article-item _feature-article-body__pixiv_illust">
        <div class="am__work">
          <div class="am__work__info">
            <a href="https://www.pixiv.net/users/424242" class="am__work__user-icon-container">
              <img src="https://i.pximg.net/user-profile/424242.png" class="am__work__uesr-icon">
            </a>
            <div class="am__work__title-container">
              <h3 class="am__work__title"><a href="https://www.pixiv.net/artworks/888001?utm_source=pixivision">Forest Light</a></h3>
              <p class="am__work__user-name">by <a href="https://www.pixiv.net/users/424242">DemoArtist</a></p>
            </div>
          </div>
          <div class="am__work__main">
            <a href="https://www.pixiv.net/artworks/888001"><img src="https://i.pximg.net/c/768x1200_80/888001_p0.jpg" class="am__work__illust"></a>
          </div>
        </div>
      </div>
      <div class="article-item _feature-article-body__caption"><div class="fab__caption"><p>DemoArtist的原创代表作</p></div></div>
      <div class="article-item _feature-article-body__subheading"><h4>特别公开绘制步骤！</h4></div>
      <div class="article-item _feature-article-body__image">
        <div class="fab__paragraph">
          <div class="fab__image-block__image center"><img src="https://i.pximg.net/imgaz/upload/process_01.png" alt=""></div>
        </div>
      </div>
      <div class="article-item _feature-article-body__caption"><div class="fab__caption"><p>草图与线稿阶段</p></div></div>
      <div class="article-item _feature-article-body__paragraph">
        <div class="fab__paragraph _medium-editor-text">
          <div style="text-align:center;"><a href="https://www.pixiv.net/users/424242"><b>&gt;&gt;前往pixiv查看更多作品&lt;&lt;</b></a></div>
        </div>
      </div>
      <div class="article-item _feature-article-body__movie">
        <div class="youtube"><iframe width="560" height="315" src="https://www.youtube.com/embed/dQw4w9WgXcQ" frameborder="0" allowfullscreen></iframe></div>
      </div>
      <div class="article-item _feature-article-body__article_card">
        <article class="_article-card inspiration">
          <div class="arc__thumbnail-container">
            <a href="https://www.pixivision.net/zh/a/12013">
              <div class="_thumbnail" style="background-image: url(https://i.pximg.net/imgaz/upload/12013_thumb.jpg)"></div>
            </a>
            <span class="arc__thumbnail-label _category-label large inspiration">专访</span>
          </div>
          <div class="arc__title-container">
            <h2 class="arc__title"><a href="https://www.pixivision.net/zh/a/12013">往期专访：John Kafka</a></h2>
          </div>
          <div class="arc__footer-container">
            <ul class="_tag-list"><li class="tls__list-item-container"><a href="/zh/t/1"><div class="tls__list-item small">专访</div></a></li></ul>
            <time datetime="2026-08-10">2026.08.10</time>
          </div>
        </article>
      </div>
    </div>
  </div>
</article>
</body>
</html>
''';

    final store = SoupStore();
    store.parseArticleHtml(
      interviewHtml,
      url: 'https://www.pixivision.net/zh/a/99001',
    );

    expect(store.isInterview, isTrue);
    expect(store.articleCategory, '专访');
    expect(store.articleTags, ['专访', '插画创作']);
    expect(store.description, '这是专访开篇导语第一段。\n\n这是专访开篇导语第二段。');
    expect(store.collectionArticles, isEmpty);

    expect(
      store.interviewBlocks.map((b) => b.type).toList(),
      [
        'profile',
        'heading',
        'question',
        'answer',
        'pixiv_illust',
        'subheading',
        'image',
        'paragraph',
        'movie',
        'article_card',
      ],
    );

    final profile = store.interviewBlocks[0];
    expect(profile.speakerName, 'DemoArtist');
    expect(profile.avatarUrl, 'https://i.pximg.net/imgaz/upload/profile.png');
    expect(profile.bio, '来自东京的插画师。\n\n擅长鲜艳配色与角色插画。');
    expect(profile.userId, 424242);
    expect(profile.links.length, 2);
    expect(profile.links[1].label, 'X');
    expect(profile.links[1].url, 'https://x.com/demoartist');

    expect(store.interviewBlocks[1].text, '创作契机与代表作');
    expect(store.interviewBlocks[2].text, '麻烦先做个自我介绍吧。');

    final answer = store.interviewBlocks[3];
    expect(answer.speakerName, 'DemoArtist');
    expect(answer.avatarUrl, 'https://i.pximg.net/imgaz/upload/profile.png');
    expect(answer.text, '大家好，我是 DemoArtist！\n\n我最喜欢描绘充满故事感的场景。');

    final illust = store.interviewBlocks[4];
    expect(illust.illustId, 888001);
    expect(illust.title, 'Forest Light');
    expect(illust.authorName, 'DemoArtist');
    expect(illust.authorId, 424242);
    expect(illust.imageUrl, 'https://i.pximg.net/c/768x1200_80/888001_p0.jpg');
    expect(illust.avatarUrl, 'https://i.pximg.net/user-profile/424242.png');
    expect(illust.caption, 'DemoArtist的原创代表作');

    expect(store.interviewBlocks[5].text, '特别公开绘制步骤！');

    final image = store.interviewBlocks[6];
    expect(image.imageUrl, 'https://i.pximg.net/imgaz/upload/process_01.png');
    expect(image.caption, '草图与线稿阶段');

    final para = store.interviewBlocks[7];
    expect(para.text, contains('前往pixiv查看更多作品'));
    expect(para.userId, 424242);
    expect(para.links.length, 1);

    final movie = store.interviewBlocks[8];
    expect(movie.videoUrl, 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
    expect(movie.imageUrl, 'https://img.youtube.com/vi/dQw4w9WgXcQ/hqdefault.jpg');

    final card = store.interviewBlocks[9];
    expect(card.articleId, 12013);
    expect(card.title, '往期专访：John Kafka');
    expect(card.articleUrl, 'https://www.pixivision.net/zh/a/12013');
    expect(card.imageUrl, 'https://i.pximg.net/imgaz/upload/12013_thumb.jpg');
    expect(card.subcategoryLabel, '专访');
  });

  test('parses real cached pixivision_interview_12176.html when available', () {
    final file = File('/tmp/pixivision_interview_12176.html');
    if (!file.existsSync()) return;
    final store = SoupStore();
    store.parseArticleHtml(
      file.readAsStringSync(),
      url: 'https://www.pixivision.net/zh/a/12176',
    );
    expect(store.isInterview, isTrue);
    expect(store.articleCategory, '专访');
    expect(store.description, contains("Artist's Spotlight"));
    expect(store.collectionArticles, isEmpty);

    int countType(String t) => store.interviewBlocks.where((b) => b.type == t).length;
    expect(countType('profile'), 1);
    expect(countType('heading'), 7);
    expect(countType('subheading'), 5);
    expect(countType('question'), 15);
    expect(countType('answer'), 16);
    expect(countType('image'), 15);
    expect(countType('pixiv_illust'), 6);
    expect(countType('movie'), 1);
    expect(countType('article_card'), 3);
    expect(countType('paragraph'), 2);

    final profile = store.interviewBlocks.firstWhere((b) => b.type == 'profile');
    expect(profile.speakerName, 'Mmiacchi_');
    expect(profile.userId, 123018145);
    expect(profile.avatarUrl, isNotEmpty);
    expect(profile.bio, contains('日裔秘鲁插画师'));
    expect(profile.links.any((l) => l.url.contains('x.com/mmiacchi_')), isTrue);

    final firstIllust = store.interviewBlocks.firstWhere((b) => b.type == 'pixiv_illust');
    expect(firstIllust.illustId, 145901853);
    expect(firstIllust.caption, 'Mmiacchi_老师的原创作品');

    final firstImage = store.interviewBlocks.firstWhere((b) => b.type == 'image');
    expect(firstImage.caption, 'Mmiacchi_老师的自信之作');

    final movie = store.interviewBlocks.firstWhere((b) => b.type == 'movie');
    expect(movie.videoUrl, 'https://www.youtube.com/watch?v=YGj21miWVGs');
    expect(movie.imageUrl, 'https://img.youtube.com/vi/YGj21miWVGs/hqdefault.jpg');

    final cards = store.interviewBlocks.where((b) => b.type == 'article_card').toList();
    expect(cards.map((c) => c.articleId).toList(), contains(12013));
    expect(cards.every((c) => (c.imageUrl ?? '').isNotEmpty), isTrue);
  });

  test('parses real cached pixivision_interview_12013.html when available', () {
    final file = File('/tmp/pixivision_interview_12013.html');
    if (!file.existsSync()) return;
    final store = SoupStore();
    store.parseArticleHtml(
      file.readAsStringSync(),
      url: 'https://www.pixivision.net/zh/a/12013',
    );
    expect(store.isInterview, isTrue);
    expect(store.description, contains('John Kafka'));
    expect(store.collectionArticles, isEmpty);

    int countType(String t) => store.interviewBlocks.where((b) => b.type == t).length;
    expect(countType('profile'), 1);
    expect(countType('heading'), 4);
    expect(countType('question'), 7);
    expect(countType('answer'), 7);
    expect(countType('pixiv_illust'), 10);
    expect(countType('movie'), 1);
    expect(countType('article_card'), 3);

    final profile = store.interviewBlocks.firstWhere((b) => b.type == 'profile');
    expect(profile.speakerName, 'John Kafka');
    expect(profile.userId, 117775967);
    expect(profile.bio, contains('韩国'));

    final movie = store.interviewBlocks.firstWhere((b) => b.type == 'movie');
    expect(movie.videoUrl, 'https://www.youtube.com/watch?v=196PsjaY5Sc');
    expect(movie.imageUrl, 'https://img.youtube.com/vi/196PsjaY5Sc/hqdefault.jpg');
  });
}
