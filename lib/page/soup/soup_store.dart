import 'package:pixez/bridge/native_feedback.dart';
import 'package:pixez/page/hello/setting/demo_mode.dart';
import 'package:pixez/network/demo_catalog.dart';
/*
 * Copyright (C) 2020. by perol_notsf, All rights reserved
 *
 * This program is free software: you can redistribute it and/or modify it under
 * the terms of the GNU General Public License as published by the Free Software
 * Foundation, either version 3 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful, but WITHOUT ANY
 * WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
 * FOR A PARTICULAR PURPOSE.  See the GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License along with
 * this program. If not, see <http://www.gnu.org/licenses/>.
 *
 */

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:dio_compatibility_layer/dio_compatibility_layer.dart';
import 'package:mobx/mobx.dart';
import 'package:html/parser.dart' show parse;
import 'package:pixez/models/amwork.dart';
import 'package:pixez/network/api_client.dart';
import 'package:html/dom.dart';
import 'package:rhttp/rhttp.dart' as r;

part 'soup_store.g.dart';

class CollectionSpotlightEntry {
  final int id;
  final String title;
  final String articleUrl;
  final String thumbnail;
  final String? category;
  final String? subcategoryLabel;
  final String? publishDate;
  final String? sectionHeading;
  final List<String> tags;

  const CollectionSpotlightEntry({
    required this.id,
    required this.title,
    required this.articleUrl,
    required this.thumbnail,
    this.category,
    this.subcategoryLabel,
    this.publishDate,
    this.sectionHeading,
    this.tags = const [],
  });
}

class InterviewLink {
  final String label;
  final String url;

  const InterviewLink({required this.label, required this.url});

  Map<String, Object?> toMap() => {
    'label': label,
    'url': url,
  };
}

class InterviewBlock {
  /// One of:
  /// `'profile'`, `'heading'`, `'subheading'`, `'paragraph'`, `'question'`,
  /// `'answer'`, `'image'`, `'pixiv_illust'`, `'movie'`, `'article_card'`.
  final String type;
  final String? text;
  final String? title;
  final String? caption;
  final String? imageUrl;
  final String? avatarUrl;
  final String? speakerName;
  final String? bio;
  final int? userId;
  final List<InterviewLink> links;
  final int? illustId;
  final String? authorName;
  final int? authorId;
  final int? articleId;
  final String? articleUrl;
  final String? publishDate;
  final String? category;
  final String? subcategoryLabel;
  final List<String> tags;
  final String? videoUrl;

  const InterviewBlock({
    required this.type,
    this.text,
    this.title,
    this.caption,
    this.imageUrl,
    this.avatarUrl,
    this.speakerName,
    this.bio,
    this.userId,
    this.links = const [],
    this.illustId,
    this.authorName,
    this.authorId,
    this.articleId,
    this.articleUrl,
    this.publishDate,
    this.category,
    this.subcategoryLabel,
    this.tags = const [],
    this.videoUrl,
  });

  InterviewBlock copyWith({String? caption}) => InterviewBlock(
    type: type,
    text: text,
    title: title,
    caption: caption ?? this.caption,
    imageUrl: imageUrl,
    avatarUrl: avatarUrl,
    speakerName: speakerName,
    bio: bio,
    userId: userId,
    links: links,
    illustId: illustId,
    authorName: authorName,
    authorId: authorId,
    articleId: articleId,
    articleUrl: articleUrl,
    publishDate: publishDate,
    category: category,
    subcategoryLabel: subcategoryLabel,
    tags: tags,
    videoUrl: videoUrl,
  );
}

class SoupStore = _SoupStoreBase with _$SoupStore;

abstract class _SoupStoreBase with Store {
  final dio = Dio(
    BaseOptions(
      headers: {
        HttpHeaders.acceptLanguageHeader: ApiClient.Accept_Language,
        'user-agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/85.0.4183.26 Safari/537.36 Edg/85.0.564.13',
        HttpHeaders.refererHeader: 'https://www.pixivision.net/zh/',
      },
    ),
  );

  ObservableList<AmWork> amWorks = ObservableList();
  List<CollectionSpotlightEntry> collectionArticles = [];
  bool isInterview = false;
  List<InterviewBlock> interviewBlocks = [];
  List<String> articleTags = [];
  String? articleTitle;
  String? articleCoverUrl;
  String? articlePublishDate;
  String? articleCategory;

  @observable
  String? description;

  bool loadFailed = false;

  @action
  fetch(String url) async {
    loadFailed = false;
    articleTags = [];
    collectionArticles = [];
    isInterview = false;
    interviewBlocks = [];
    articleTitle = null;
    articleCoverUrl = null;
    articlePublishDate = null;
    articleCategory = null;
    if (DemoMode.active) {
      final catalog = DemoCatalog.instance;
      final parsedId =
          int.tryParse(Uri.tryParse(url)?.pathSegments.lastOrNull ?? '') ?? 0;
      if (parsedId == 12176) {
        articleTitle = '揭秘插画创作过程！ - 插画师晴川老师的色彩灵感与风景创作专访 -';
        articleCategory = '专访';
        articlePublishDate = DemoCatalog.date.substring(0, 10);
        articleCoverUrl = catalog.photo(3, 764, 400);
        description =
            '「Artist\'s Spotlight」是一档采访活跃于 pixiv 的创作者的系列专访栏目。\n\n本期嘉宾是擅长柔和光影与自然风景的插画师晴川老师，与我们分享了近期代表作的配色心得、草图到成稿的完整流程，以及坚持每周创作的小秘诀。';
        articleTags = ['专访', '插画师专访', '插画创作', 'Artist\'s Spotlight'];
        amWorks.clear();
        amWorks.addAll([catalog.articleWork(1), catalog.articleWork(4)]);
        isInterview = true;
        interviewBlocks = [
          InterviewBlock(
            type: 'profile',
            speakerName: '晴川',
            avatarUrl: catalog.avatar(1),
            bio:
                '风景与日常系插画师。\n\n擅长运用温暖通透的水彩质感与细腻光影，描绘雨后街道、湖畔散步与季节更替中的宁静瞬间。',
            userId: 1,
            links: const [
              InterviewLink(label: 'pixiv', url: 'https://www.pixiv.net/users/1'),
              InterviewLink(label: 'X', url: 'https://x.com/example_studio1'),
            ],
          ),
          const InterviewBlock(
            type: 'heading',
            text: '晴川老师的创作起点与代表作品',
          ),
          const InterviewBlock(
            type: 'question',
            text: '麻烦老师先做个简单的自我介绍，并聊聊平时最常创作的题材吧。',
          ),
          InterviewBlock(
            type: 'answer',
            speakerName: '晴川',
            avatarUrl: catalog.avatar(1),
            text:
                '大家好，我是晴川！平时最喜欢把散步途中偶遇的光线和云朵画进作品里。\n\n无论是雨后的湖面反光，还是清晨窗边飘动的植物影子，都常常成为我构思色彩层次的起点。',
          ),
          InterviewBlock(
            type: 'pixiv_illust',
            illustId: 1,
            title: catalog.title(1),
            authorName: '晴川',
            authorId: 1,
            imageUrl: catalog.photo(1, 800, 1160),
            avatarUrl: catalog.avatar(1),
            caption: '晴川老师的代表作之一',
          ),
          const InterviewBlock(
            type: 'heading',
            text: '揭秘自信之作的创作流程！',
          ),
          const InterviewBlock(
            type: 'subheading',
            text: '特别公开部分绘制过程！',
          ),
          const InterviewBlock(
            type: 'question',
            text: '在丰富色彩的画面中，如何保持整体色调的平衡与呼吸感呢？',
          ),
          InterviewBlock(
            type: 'answer',
            speakerName: '晴川',
            avatarUrl: catalog.avatar(1),
            text:
                '我会先确定画面的主光源与冷暖对比，再用低饱和度的环境色串联背景，把最高饱和度留给视觉中心。',
          ),
          InterviewBlock(
            type: 'image',
            imageUrl: catalog.photo(6, 1080, 1080),
            caption: '草图与色稿阶段的光影测试',
          ),
          InterviewBlock(
            type: 'pixiv_illust',
            illustId: 4,
            title: catalog.title(4),
            authorName: '晴川',
            authorId: 1,
            imageUrl: catalog.photo(4, 1200, 800),
            avatarUrl: catalog.avatar(1),
          ),
          const InterviewBlock(
            type: 'paragraph',
            text: '>> 前往 pixiv 查看晴川老师的更多作品 <<',
            userId: 1,
            links: [
              InterviewLink(
                label: '前往 pixiv 查看晴川老师的更多作品',
                url: 'https://www.pixiv.net/users/1',
              ),
            ],
          ),
          const InterviewBlock(
            type: 'heading',
            text: '由此观看晴川老师的访谈视频！',
          ),
          InterviewBlock(
            type: 'movie',
            title: 'YouTube 专访视频',
            videoUrl: 'https://www.youtube.com/watch?v=YGj21miWVGs',
            imageUrl: catalog.photo(8, 1200, 720),
          ),
          const InterviewBlock(
            type: 'heading',
            text: '往期 Artist\'s Spotlight 专访回顾',
          ),
          InterviewBlock(
            type: 'article_card',
            articleId: 12288,
            title: '迎冬之时不容错过的特辑♡ - 热门插画特辑合集 -',
            articleUrl: 'https://www.pixivision.net/zh/a/12288',
            imageUrl: catalog.photo(2, 764, 400),
            publishDate: DemoCatalog.date.substring(0, 10),
            category: 'spotlight',
            subcategoryLabel: '特辑合集',
            tags: const ['月度人气文章', '特辑合集'],
          ),
          InterviewBlock(
            type: 'article_card',
            articleId: 1,
            title: '小心大灰狼！ - 小红帽插画特辑 -',
            articleUrl: 'https://www.pixivision.net/zh/a/1',
            imageUrl: catalog.photo(1, 764, 400),
            publishDate: DemoCatalog.date.substring(0, 10),
            category: 'spotlight',
            subcategoryLabel: '插画特辑',
            tags: const ['插画', '精选'],
          ),
        ];
        return;
      }
      if (parsedId == 12288) {
        articleTitle = '迎冬之时不容错过的特辑♡ - 热门插画特辑合集 -';
        articleCategory = '插画特辑';
        articlePublishDate = DemoCatalog.date.substring(0, 10);
        description =
            '街头的灯饰陆续亮起，季节交替的气氛越来越浓厚。\n\n本合集精选了多篇备受喜爱的插画特辑，点击任意特辑卡片即可进入对应亮点阅读界面，欣赏其中收录的全部作品。';
        articleTags = ['月度人气文章', '特辑合集', '插画'];
        amWorks.clear();
        const demoChildren = [
          (1, '小心大灰狼！ - 小红帽插画特辑 -', '人气插画特辑'),
          (2, '听见雨落的声音 - 雨后风景插画特辑 -', '人气插画特辑'),
          (3, '在窗边读一页诗 - 午后阳光插画特辑 -', '人气插画特辑'),
          (4, '沿着海岸线远行 - 夏日潮汐插画特辑 -', '编辑精选特辑'),
          (5, '微风吹过山野 - 森林散步插画特辑 -', '编辑精选特辑'),
          (6, '街角的温暖灯光 - 黄昏城市插画特辑 -', '编辑精选特辑'),
        ];
        collectionArticles = [
          for (final (childId, childTitle, heading) in demoChildren)
            CollectionSpotlightEntry(
              id: childId,
              title: childTitle,
              articleUrl: 'https://www.pixivision.net/zh/a/$childId',
              thumbnail: catalog.photo(childId, 764, 400),
              category: 'spotlight',
              subcategoryLabel: '插画特辑',
              publishDate: DemoCatalog.date.substring(0, 10),
              sectionHeading: heading,
              tags: const ['插画', '精选'],
            ),
        ];
        return;
      }
      description =
          '《小红帽》是大家耳熟能详的童话故事，充满童话色彩却又带着一丝奇幻气息的世界观，也是其魅力之一。在静谧森林与林间小径的光影深处，鲜艳的红色披风格外醒目。\n\n今天为大家带来精选插画特辑。快来看看吧。';
      articleTags = ['童话', '披风', '森林', '幻想风景', '插画特辑'];
      amWorks.clear();
      amWorks.addAll(
        catalog.ids
            .skip(parsedId % 24)
            .take(12)
            .map(catalog.articleWork),
      );
      return;
    }
    try {
      try {
        final compatibleClient = await r.RhttpCompatibleClient.create();
        dio.httpClientAdapter = ConversionLayerAdapter(compatibleClient);
      } catch (_) {}
      await _fetchArticleHtml(url);
    } on DioException {
      // Fallback to system IOHttpClientAdapter in case rhttp DNS/TLS differs on pixivision.net
      try {
        dio.httpClientAdapter = IOHttpClientAdapter();
        await _fetchArticleHtml(url);
        return;
      } catch (_) {}
      loadFailed = true;
      NativeFeedback.showText(text: "404 NOT FOUND");
    } catch (_) {
      loadFailed = true;
    }
  }

  String _normalizeArticleUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.host.contains('pixivision.net')) return trimmed;
    final lang = ApiClient.Accept_Language.toLowerCase();
    String? targetLang;
    if (lang.startsWith('zh-tw') || lang.startsWith('zh-hk')) {
      targetLang = 'zh-tw';
    } else if (lang.startsWith('zh')) {
      targetLang = 'zh';
    } else if (lang.startsWith('en')) {
      targetLang = 'en';
    } else if (lang.startsWith('ko')) {
      targetLang = 'ko';
    }
    if (targetLang == null) return trimmed;
    final segs = List<String>.of(uri.pathSegments);
    final aIndex = segs.indexOf('a');
    if (aIndex == 0) {
      segs.insert(0, targetLang);
    } else if (aIndex == 1 &&
        const {'ja', 'zh', 'zh-tw', 'en', 'ko', 'id', 'th', 'ms'}
            .contains(segs[0])) {
      segs[0] = targetLang;
    }
    return uri.replace(scheme: 'https', pathSegments: segs).toString();
  }

  String _normalizeInlineText(String raw) {
    return raw.replaceAll('\u00A0', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  List<String> _extractCleanParagraphs(Element node) {
    // Unwrap outer container (`_feature-article-body__paragraph` -> `.fab__paragraph`)
    // so mixed `<div>` and `<p>` blocks (e.g. Pixivision 12288) are all preserved in order.
    final inner = node.classes.contains('_medium-editor-text') ||
            node.classes.contains('fab__paragraph') ||
            node.classes.contains('answer-text')
        ? node
        : (node.querySelector('.answer-text, .fab__paragraph, ._medium-editor-text') ??
            node);
    final out = <String>[];
    final blockChildren = inner.children
        .where((e) => const {'p', 'div', 'blockquote', 'li'}.contains(e.localName))
        .toList();
    if (blockChildren.isNotEmpty) {
      for (final block in blockChildren) {
        final text = _normalizeInlineText(block.text);
        if (text.isNotEmpty && !_isPixivPromoFooter(text)) {
          out.add(text);
        }
      }
    } else {
      final raw = _normalizeInlineText(inner.text);
      if (raw.isNotEmpty && !_isPixivPromoFooter(raw)) {
        out.add(raw);
      }
    }
    return out;
  }

  static final RegExp _bgUrlRegex = RegExp(
    r'''url\(\s*['"]?([^'"\)]+)['"]?\s*\)''',
    caseSensitive: false,
  );

  static final RegExp _pixivUserIdRegex = RegExp(r'/users/(\d+)');
  static final RegExp _pixivArtworkIdRegex = RegExp(r'/artworks/(\d+)');
  static final RegExp _youtubeIdRegex = RegExp(
    r'(?:youtube(?:-nocookie)?\.com/(?:embed/|shorts/|live/)|youtu\.be/)([A-Za-z0-9_-]{6,})',
    caseSensitive: false,
  );
  static final RegExp _leadingQuestionDashRegex = RegExp(r'^[─—–―\-]+\s*');

  String _resolvePixivisionUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) {
      return 'https:$trimmed';
    }
    if (trimmed.startsWith('/')) {
      return 'https://www.pixivision.net$trimmed';
    }
    return 'https://www.pixivision.net/$trimmed';
  }

  int _extractPixivUserId(String href) {
    final match = _pixivUserIdRegex.firstMatch(href);
    if (match != null) {
      return int.tryParse(match.group(1) ?? '') ?? 0;
    }
    return 0;
  }

  int _extractPixivIllustId(String href) {
    final match = _pixivArtworkIdRegex.firstMatch(href);
    if (match != null) {
      return int.tryParse(match.group(1) ?? '') ?? 0;
    }
    return 0;
  }

  String? _extractYoutubeVideoId(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    final match = _youtubeIdRegex.firstMatch(trimmed);
    if (match != null && match.groupCount >= 1) {
      return match.group(1);
    }
    final uri = Uri.tryParse(trimmed);
    final v = uri?.queryParameters['v'];
    if (v != null && v.length >= 6) return v;
    return null;
  }

  int _extractPixivisionArticleId(String href) {
    final uri = Uri.tryParse(_resolvePixivisionUrl(href));
    if (uri == null) return 0;
    final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final aIndex = segs.indexOf('a');
    if (aIndex >= 0 && aIndex + 1 < segs.length) {
      return int.tryParse(segs[aIndex + 1]) ?? 0;
    }
    if (segs.isNotEmpty) {
      return int.tryParse(segs.last) ?? 0;
    }
    return 0;
  }

  List<InterviewBlock> _parseInterviewBlocks(
    Element featureBody, {
    required int currentArticleId,
    required Set<Element> skippedIntroElements,
  }) {
    final blocks = <InterviewBlock>[];
    String? primarySpeakerName;
    String? primarySpeakerAvatar;

    for (final child in featureBody.children) {
      if (skippedIntroElements.contains(child)) continue;
      final cls = child.attributes['class'] ?? '';

      if (cls.contains('article_thumbnail') ||
          cls.contains('table_of_contents')) {
        continue;
      }

      // 1) Artist profile card (`.making-profile`)
      if (cls.contains('profile') ||
          child.querySelector('.making-profile') != null) {
        final profileRoot = child.querySelector('.making-profile') ?? child;
        final portraitImg = profileRoot.querySelector('.profile-wrapper > img') ??
            profileRoot.querySelector('img');
        final rawAvatar = (portraitImg?.attributes['src'] ??
                portraitImg?.attributes['data-src'] ??
                '')
            .trim();
        final avatarUrl = rawAvatar.isEmpty ? null : _resolvePixivisionUrl(rawAvatar);

        String? speakerName;
        String? bio;
        int? userId;
        final links = <InterviewLink>[];
        final seenLinks = <String>{};

        final contentList = profileRoot.querySelectorAll('.profile-contents > ul > li');
        final listItems = contentList.isNotEmpty
            ? contentList
            : profileRoot.querySelectorAll('.profile-contents li');

        for (final li in listItems) {
          if (li.classes.contains('_medium-editor-text')) {
            final bioParas = _extractCleanParagraphs(li);
            if (bioParas.isNotEmpty) {
              bio = bioParas.join('\n\n');
            }
            continue;
          }
          final anchors = li.querySelectorAll('a[href]');
          if (anchors.isNotEmpty) {
            for (final a in anchors) {
              final href = (a.attributes['href'] ?? '').trim();
              if (href.isEmpty) continue;
              final resolvedHref = _resolvePixivisionUrl(href);
              final uid = _extractPixivUserId(resolvedHref);
              if (uid > 0 && (userId == null || userId == 0)) {
                userId = uid;
              }
              var label = _normalizeInlineText(a.text);
              if (label.isEmpty) {
                label = Uri.tryParse(resolvedHref)?.host ?? resolvedHref;
              }
              if (seenLinks.add(resolvedHref)) {
                links.add(InterviewLink(label: label, url: resolvedHref));
              }
            }
            continue;
          }
          if (speakerName == null) {
            final nameText = _normalizeInlineText(li.text);
            if (nameText.isNotEmpty) {
              speakerName = nameText;
            }
          }
        }
        speakerName ??= _normalizeInlineText(portraitImg?.attributes['alt'] ?? '');
        if (speakerName.isEmpty) speakerName = null;

        if (primarySpeakerName == null && speakerName != null) {
          primarySpeakerName = speakerName;
          primarySpeakerAvatar = avatarUrl;
        }
        if (speakerName != null || bio != null || avatarUrl != null) {
          blocks.add(
            InterviewBlock(
              type: 'profile',
              speakerName: speakerName,
              avatarUrl: avatarUrl,
              bio: bio,
              userId: userId,
              links: links,
            ),
          );
        }
        continue;
      }

      // 2) Subheading (MUST check before `heading` since `'subheading'.contains('heading')`)
      if (cls.contains('subheading')) {
        final subText = _normalizeInlineText(
          child.querySelector('h4, h5, h3, h2')?.text ?? child.text,
        );
        if (subText.isNotEmpty) {
          blocks.add(InterviewBlock(type: 'subheading', text: subText));
        }
        continue;
      }

      // 3) Section heading
      if (cls.contains('heading')) {
        final hText = _normalizeInlineText(
          child.querySelector('h2, h3, h4')?.text ?? child.text,
        );
        if (hText.isNotEmpty) {
          blocks.add(InterviewBlock(type: 'heading', text: hText));
        }
        continue;
      }

      // 4) Interview Question (`.fab__paragraph.question`)
      if (cls.contains('question') ||
          child.querySelector('.fab__paragraph.question') != null) {
        final paras = _extractCleanParagraphs(child);
        if (paras.isNotEmpty) {
          final cleaned = paras
              .join('\n\n')
              .replaceFirst(_leadingQuestionDashRegex, '')
              .trim();
          if (cleaned.isNotEmpty) {
            blocks.add(InterviewBlock(type: 'question', text: cleaned));
          }
        }
        continue;
      }

      // 5) Interview Answer (`.answer.fab__paragraph`)
      if (cls.contains('answer') ||
          child.querySelector('.answer.fab__paragraph, .answer-text') != null) {
        final answerRoot = child.querySelector('.answer.fab__paragraph') ?? child;
        final avatarImg = answerRoot.querySelector('img');
        final rawAvatar = (avatarImg?.attributes['src'] ??
                avatarImg?.attributes['data-src'] ??
                '')
            .trim();
        final avatarUrl = rawAvatar.isEmpty ? null : _resolvePixivisionUrl(rawAvatar);
        final textContainer = answerRoot.querySelector('.answer-text') ?? answerRoot;
        final paras = _extractCleanParagraphs(textContainer);
        if (paras.isNotEmpty) {
          final altSpeaker = _normalizeInlineText(avatarImg?.attributes['alt'] ?? '');
          final speaker = altSpeaker.isNotEmpty
              ? altSpeaker
              : ((avatarUrl != null && avatarUrl == primarySpeakerAvatar)
                  ? primarySpeakerName
                  : primarySpeakerName);
          blocks.add(
            InterviewBlock(
              type: 'answer',
              text: paras.join('\n\n'),
              avatarUrl: avatarUrl,
              speakerName: speaker,
            ),
          );
        }
        continue;
      }

      // 6) Adjacent caption (`.fab__caption`) — attach to preceding image / pixiv_illust / movie
      if (cls.contains('caption') ||
          child.querySelector('.fab__caption') != null) {
        final capNode = child.querySelector('.fab__caption') ?? child;
        final capText = _extractCleanParagraphs(capNode).join('\n');
        if (capText.isNotEmpty && blocks.isNotEmpty) {
          final prev = blocks.last;
          if ((prev.type == 'image' ||
                  prev.type == 'pixiv_illust' ||
                  prev.type == 'movie') &&
              (prev.caption == null || prev.caption!.isEmpty)) {
            blocks[blocks.length - 1] = prev.copyWith(caption: capText);
          }
        }
        continue;
      }

      // 7) Embedded Pixiv artwork (`.am__work`)
      if (cls.contains('pixiv_illust') ||
          child.querySelector('.am__work') != null) {
        final workRoot = child.querySelector('.am__work') ?? child;
        int illustId = 0;
        int authorId = 0;
        String? title;
        String? authorName;
        for (final a in workRoot.querySelectorAll('a[href]')) {
          final href = a.attributes['href'] ?? '';
          if (illustId == 0 && href.contains('/artworks/')) {
            illustId = _extractPixivIllustId(href);
          }
          if (authorId == 0 && href.contains('/users/')) {
            authorId = _extractPixivUserId(href);
          }
        }
        final h3 = workRoot.querySelector('h3.am__work__title, h3');
        if (h3 != null) {
          title = _normalizeInlineText(h3.text);
        }
        final userAnchor = workRoot.querySelector('.am__work__user-name a');
        if (userAnchor != null) {
          authorName = _normalizeInlineText(userAnchor.text);
        } else {
          final userP = workRoot.querySelector('.am__work__user-name, p');
          if (userP != null) {
            authorName = _normalizeInlineText(userP.text)
                .replaceFirst(RegExp(r'^by\s+', caseSensitive: false), '')
                .trim();
          }
        }
        final illustImg = workRoot.querySelector('img.am__work__illust') ??
            workRoot.querySelector('.am__work__main img');
        final avatarImg = workRoot.querySelector(
              'img.am__work__uesr-icon, img.am__work__user-icon, .am__work__user-icon-container img',
            );
        final allImgs = workRoot.querySelectorAll('img');
        final rawImageUrl = (illustImg?.attributes['src'] ??
                illustImg?.attributes['data-src'] ??
                (allImgs.length >= 2
                    ? (allImgs[1].attributes['src'] ?? allImgs[1].attributes['data-src'])
                    : (allImgs.isNotEmpty
                        ? (allImgs.last.attributes['src'] ?? allImgs.last.attributes['data-src'])
                        : null)) ??
                '')
            .trim();
        final rawAvatarUrl = (avatarImg?.attributes['src'] ??
                avatarImg?.attributes['data-src'] ??
                (allImgs.length >= 2
                    ? (allImgs.first.attributes['src'] ?? allImgs.first.attributes['data-src'])
                    : null) ??
                '')
            .trim();
        final inlineDesc = workRoot.querySelector('.illust__description');
        final inlineCaption = inlineDesc == null
            ? ''
            : _extractCleanParagraphs(inlineDesc).join('\n');

        if (illustId > 0) {
          blocks.add(
            InterviewBlock(
              type: 'pixiv_illust',
              illustId: illustId,
              title: (title != null && title.isNotEmpty) ? title : '#$illustId',
              authorName: authorName ?? '',
              authorId: authorId,
              imageUrl: rawImageUrl.isEmpty ? null : _resolvePixivisionUrl(rawImageUrl),
              avatarUrl: rawAvatarUrl.isEmpty ? null : _resolvePixivisionUrl(rawAvatarUrl),
              caption: inlineCaption.isEmpty ? null : inlineCaption,
            ),
          );
        }
        continue;
      }

      // 8) Editorial image (`.fab__image-block__image img`)
      if (cls.contains('image') ||
          child.querySelector('.fab__image-block__image img') != null) {
        final img = child.querySelector('.fab__image-block__image img') ??
            child.querySelector('img');
        final rawSrc = (img?.attributes['src'] ?? img?.attributes['data-src'] ?? '').trim();
        if (rawSrc.isNotEmpty) {
          final inlineCapEl = child.querySelector('.fab__caption');
          final inlineCap = inlineCapEl == null
              ? ''
              : _extractCleanParagraphs(inlineCapEl).join('\n');
          blocks.add(
            InterviewBlock(
              type: 'image',
              imageUrl: _resolvePixivisionUrl(rawSrc),
              caption: inlineCap.isEmpty ? null : inlineCap,
            ),
          );
        }
        continue;
      }

      // 9) Embedded YouTube movie (`iframe`)
      if (cls.contains('movie') ||
          child.querySelector('iframe[src*="youtube"], iframe[src*="youtu.be"]') != null) {
        final iframe = child.querySelector('iframe[src]');
        final rawSrc = (iframe?.attributes['src'] ?? '').trim();
        if (rawSrc.isNotEmpty) {
          final videoId = _extractYoutubeVideoId(rawSrc);
          final watchUrl = videoId != null
              ? 'https://www.youtube.com/watch?v=$videoId'
              : _resolvePixivisionUrl(rawSrc);
          final thumbUrl = videoId != null
              ? 'https://img.youtube.com/vi/$videoId/hqdefault.jpg'
              : null;
          blocks.add(
            InterviewBlock(
              type: 'movie',
              title: 'YouTube',
              videoUrl: watchUrl,
              imageUrl: thumbUrl,
            ),
          );
        }
        continue;
      }

      // 10) Related past interviews / spotlight article card
      if (cls.contains('article_card') ||
          child.querySelector('article._article-card, ._article-card') != null) {
        final entry = _parseCollectionCard(
          child,
          currentArticleId: currentArticleId,
        );
        if (entry != null) {
          blocks.add(
            InterviewBlock(
              type: 'article_card',
              articleId: entry.id,
              title: entry.title,
              articleUrl: entry.articleUrl,
              imageUrl: entry.thumbnail.isEmpty ? null : entry.thumbnail,
              publishDate: entry.publishDate,
              category: entry.category,
              subcategoryLabel: entry.subcategoryLabel,
              tags: entry.tags,
            ),
          );
        }
        continue;
      }

      // 11) Editorial body paragraph (avoiding duplicates with Q&A / caption / profile)
      if (cls.contains('paragraph') ||
          child.localName == 'p' ||
          child.querySelector('.fab__paragraph') != null) {
        final paras = _extractCleanParagraphs(child);
        if (paras.isNotEmpty) {
          int? userId;
          final links = <InterviewLink>[];
          final seenLinks = <String>{};
          for (final a in child.querySelectorAll('a[href]')) {
            final href = (a.attributes['href'] ?? '').trim();
            if (href.isEmpty || href.startsWith('#')) continue;
            final resolvedHref = _resolvePixivisionUrl(href);
            final uid = _extractPixivUserId(resolvedHref);
            if (uid > 0 && (userId == null || userId == 0)) {
              userId = uid;
            }
            var label = _normalizeInlineText(a.text);
            if (label.isEmpty) {
              label = Uri.tryParse(resolvedHref)?.host ?? resolvedHref;
            }
            if (seenLinks.add(resolvedHref)) {
              links.add(InterviewLink(label: label, url: resolvedHref));
            }
          }
          blocks.add(
            InterviewBlock(
              type: 'paragraph',
              text: paras.join('\n\n'),
              userId: userId,
              links: links,
            ),
          );
        }
      }
    }

    return blocks;
  }

  CollectionSpotlightEntry? _parseCollectionCard(
    Element cardRoot, {
    required int currentArticleId,
    String? sectionHeading,
  }) {
    final card = cardRoot.classes.contains('_article-card')
        ? cardRoot
        : (cardRoot.querySelector('article._article-card, ._article-card') ??
            cardRoot);

    String? articleHref;
    int articleId = 0;
    for (final a in card.querySelectorAll('a[href]')) {
      final href = a.attributes['href'] ?? '';
      if (href.contains('/a/')) {
        final id = _extractPixivisionArticleId(href);
        if (id > 0) {
          articleHref = _resolvePixivisionUrl(href);
          articleId = id;
          break;
        }
      }
    }
    if (articleHref == null || articleId <= 0 || articleId == currentArticleId) {
      return null;
    }

    String title =
        card.querySelector('.arc__title a, .arc__title, h2 a, h2, h3 a, h3')?.text
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim() ??
            '';
    if (title.isEmpty) {
      title = 'Pixivision #$articleId';
    }

    String thumbnail = '';
    final thumbEl = card.querySelector('._thumbnail');
    if (thumbEl != null) {
      final style = thumbEl.attributes['style'] ?? '';
      final match = _bgUrlRegex.firstMatch(style);
      if (match != null && match.groupCount >= 1) {
        thumbnail = (match.group(1) ?? '').trim();
      }
    }
    if (thumbnail.isEmpty) {
      final img = card.querySelector('img');
      thumbnail = (img?.attributes['src'] ?? img?.attributes['data-src'] ?? '').trim();
    }

    final catLabel = card
        .querySelector('.arc__thumbnail-label, ._category-label')
        ?.text
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final timeEl = card.querySelector('time');
    String? publishDate = timeEl?.attributes['datetime']?.trim();
    if (publishDate == null || publishDate.isEmpty) {
      final rawDate = timeEl?.text.trim() ?? '';
      if (rawDate.isNotEmpty) {
        publishDate = rawDate.replaceAll('.', '-');
      }
    }

    final childTags = <String>[];
    final seenChildTags = <String>{};
    for (final tagEl in card.querySelectorAll('._tag-list a, .tls__list-item')) {
      final t = tagEl.text.replaceAll('#', '').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isNotEmpty && t.length <= 40 && seenChildTags.add(t)) {
        childTags.add(t);
      }
    }

    return CollectionSpotlightEntry(
      id: articleId,
      title: title,
      articleUrl: articleHref,
      thumbnail: thumbnail,
      category: 'spotlight',
      subcategoryLabel: (catLabel != null && catLabel.isNotEmpty) ? catLabel : null,
      publishDate: publishDate,
      sectionHeading:
          (sectionHeading != null && sectionHeading.isNotEmpty) ? sectionHeading : null,
      tags: childTags,
    );
  }

  bool _isPixivPromoFooter(String text) {
    return text.contains('立刻注册pixiv') ||
        text.contains('pixiv上已有一亿多件') ||
        text.contains('馬上註冊pixiv') ||
        text.contains('Sign up for pixiv');
  }

  Future<void> _fetchArticleHtml(String url) async {
    final normalizedUrl = _normalizeArticleUrl(url);
    final response = await dio.get<String>(
      normalizedUrl,
      options: Options(
        responseType: ResponseType.plain,
        headers: {
          HttpHeaders.acceptLanguageHeader: ApiClient.Accept_Language,
          HttpHeaders.refererHeader: 'https://www.pixivision.net/',
        },
      ),
    );
    parseArticleHtml(response.data ?? '', url: normalizedUrl);
  }

  void parseArticleHtml(String html, {required String url}) {
    final currentArticleId = _extractPixivisionArticleId(url);
    final document = parse(html);
    amWorks.clear();
    collectionArticles = [];
    isInterview = false;
    interviewBlocks = [];
    articleTags = [];
    articleTitle = null;
    articleCoverUrl = null;
    articlePublishDate = null;
    articleCategory = null;

    final article =
        document.querySelector('article.am__article-body-container') ??
            document.querySelector('article') ??
            document.body;
    if (article == null) {
      description = '';
      return;
    }

    // Hydrate top-level header metadata (useful when opening an article directly by Pixivision ID).
    final headerEl = article.querySelector('header.am__header') ??
        article.querySelector('header');
    final h1Text = headerEl
        ?.querySelector('h1.am__title, h1')
        ?.text
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (h1Text != null && h1Text.isNotEmpty) {
      articleTitle = h1Text;
    }
    final headerCat = headerEl
        ?.querySelector('._category-label')
        ?.text
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (headerCat != null && headerCat.isNotEmpty) {
      articleCategory = headerCat;
    }
    final headerTime = headerEl?.querySelector('time');
    final headerDate = headerTime?.attributes['datetime']?.trim() ??
        headerTime?.text.trim().replaceAll('.', '-');
    if (headerDate != null && headerDate.isNotEmpty) {
      articlePublishDate = headerDate;
    }
    final ogImage = document
        .querySelector('meta[property="og:image"]')
        ?.attributes['content']
        ?.trim();
    if (ogImage != null && ogImage.isNotEmpty) {
      articleCoverUrl = ogImage;
    }

    // 1) Extract article lead/introduction (`导语`) reliably across BOTH:
    //    - Modern `_feature-article-body` Pixivision issues (`._feature-article-body__paragraph` / `.fab__paragraph` BEFORE the first artwork, profile, heading, or collection card)
    //    - Classic `.am__description` Pixivision issues
    //    NEVER fall back to `<header class="am__header">`, which only contains category/date/title/tags!
    final introParagraphs = <String>[];
    final introElements = <Element>{};

    final classicDesc = article.querySelector('.am__description');
    if (classicDesc != null) {
      introParagraphs.addAll(_extractCleanParagraphs(classicDesc));
    }

    final featureBody = article.querySelector('._feature-article-body') ??
        article.querySelector('.am__body');
    if (introParagraphs.isEmpty && featureBody != null) {
      for (final child in featureBody.children) {
        final cls = child.attributes['class'] ?? '';
        // Stop once we reach the first featured artwork, heading, profile, Q&A, TOC, or embedded collection card
        // so footer/promo paragraphs or body sections are not merged into the lead intro.
        if (cls.contains('pixiv_illust') ||
            cls.contains('am__work') ||
            cls.contains('article_card') ||
            cls.contains('heading') ||
            cls.contains('profile') ||
            cls.contains('question') ||
            cls.contains('answer') ||
            cls.contains('table_of_contents') ||
            cls.contains('movie') ||
            child.querySelector(
                  '.am__work, a[href*="/artworks/"], ._article-card, .making-profile, .fab__paragraph.question, .answer.fab__paragraph',
                ) !=
                null) {
          if (introParagraphs.isNotEmpty) break;
          continue;
        }
        if (cls.contains('paragraph') ||
            cls.contains('description') ||
            child.localName == 'p') {
          final extracted = _extractCleanParagraphs(child);
          if (extracted.isNotEmpty) {
            introParagraphs.addAll(extracted);
            introElements.add(child);
          }
        } else {
          final nestedPara = child.querySelector('.fab__paragraph, .am__description');
          if (nestedPara != null) {
            final extracted = _extractCleanParagraphs(nestedPara);
            if (extracted.isNotEmpty) {
              introParagraphs.addAll(extracted);
              introElements.add(child);
            }
          }
        }
      }
    }

    if (introParagraphs.isEmpty) {
      for (final node in article.querySelectorAll('.fab__paragraph, .am__description')) {
        if (node.classes.contains('question') || node.classes.contains('answer')) {
          continue;
        }
        introParagraphs.addAll(_extractCleanParagraphs(node));
        if (introParagraphs.isNotEmpty) break;
      }
    }

    if (introParagraphs.isEmpty) {
      final metaDesc = document
              .querySelector('meta[property="og:description"]')
              ?.attributes['content']
              ?.trim() ??
          document
              .querySelector('meta[name="description"]')
              ?.attributes['content']
              ?.trim() ??
          '';
      if (metaDesc.isNotEmpty) introParagraphs.add(metaDesc);
    }
    description = introParagraphs.join('\n\n').trim();

    // 2) Extract Pixivision article header tags strictly from the article's own header
    //    so embedded `_article-card` child tags in collection articles never leak into the parent.
    final seenTags = <String>{};
    final tagScope = headerEl ?? article;
    for (final node in tagScope.querySelectorAll(
      '.am__header-tags a, .tls__list-item, .tls__list-item-container a, ._tag-list a, a[href*="/t/"], a[href*="/tag/"]',
    )) {
      if (headerEl == null && node.parent?.classes.contains('_article-card') == true) {
        continue;
      }
      final t = node.text.replaceAll('#', '').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isNotEmpty && t.length <= 40 && seenTags.add(t)) {
        articleTags.add(t);
      }
    }

    // 3) Detect Pixivision Interview articles (e.g. Artist's Spotlight / 专访)
    //    and parse every block in exact DOM order.
    final hasInterviewMarkers = featureBody != null &&
        featureBody.querySelector(
              '.making-profile, ._feature-article-body__profile, '
              '.fab__paragraph.question, ._feature-article-body__question, '
              '.answer.fab__paragraph, ._feature-article-body__answer',
            ) !=
            null;
    if (hasInterviewMarkers) {
      final blocks = _parseInterviewBlocks(
        featureBody,
        currentArticleId: currentArticleId,
        skippedIntroElements: introElements,
      );
      if (blocks.isNotEmpty) {
        isInterview = true;
        interviewBlocks = blocks;
      }
    }

    // 4) Extract embedded collection spotlight cards (e.g. monthly roundup issues like /zh/a/12288)
    //    strictly within the primary article body while tracking section headings.
    //    Skip for interview articles, which keep related past interviews inline as `article_card` blocks.
    if (!isInterview && featureBody != null) {
      String? activeHeading;
      final seenCollectionIds = <int>{};
      for (final child in featureBody.children) {
        final cls = child.attributes['class'] ?? '';
        if (cls.contains('heading')) {
          final hText = child
              .querySelector('h2, h3, h4')
              ?.text
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
          if (hText != null && hText.isNotEmpty) {
            activeHeading = hText;
          }
          continue;
        }
        if (cls.contains('article_card') ||
            child.querySelector('article._article-card, ._article-card') != null) {
          final entry = _parseCollectionCard(
            child,
            currentArticleId: currentArticleId,
            sectionHeading: activeHeading,
          );
          if (entry != null && seenCollectionIds.add(entry.id)) {
            collectionArticles.add(entry);
          }
        }
      }
    }

    // 5) Extract featured artworks across all Pixivision DOM layouts.
    final bodyEl = article.querySelector('.am__body') ?? article;
    var nodes = bodyEl.children;
    if (nodes.isNotEmpty &&
        (nodes.first.attributes['class'] ?? '').contains('_feature')) {
      nodes = nodes.first.children;
    }
    final candidateNodes = <Element>[
      for (final n in nodes)
        if ((n.attributes['class'] ?? '').contains('illust') ||
            n.querySelector('a[href*="artworks"]') != null)
          n,
    ];
    if (candidateNodes.isEmpty) {
      candidateNodes.addAll(
        article.querySelectorAll('.am__work, [class*="am__work"]'),
      );
    }

    final seenArtworkLinks = <String>{};
    for (final value in candidateNodes) {
      try {
        final amWork = AmWork();
        for (final aa in value.getElementsByTagName('a')) {
          final href = aa.attributes['href'];
          if (href == null || href.isEmpty) continue;
          final uri = Uri.tryParse(href);
          final segments = uri?.pathSegments ?? const <String>[];
          final isArtwork = href.contains('/artworks/') ||
              (segments.length >= 2 &&
                  segments[segments.length - 2] == 'artworks');
          final isUser = href.contains('/users/') ||
              (segments.length >= 2 &&
                  segments[segments.length - 2] == 'users');

          if (isArtwork && amWork.arworkLink == null) {
            amWork.arworkLink = href;
            final imgs = value.getElementsByTagName('img');
            if (imgs.length >= 2) {
              amWork.showImage =
                  imgs[1].attributes['src'] ?? imgs[1].attributes['data-src'];
            } else if (imgs.isNotEmpty) {
              amWork.showImage =
                  imgs.last.attributes['src'] ?? imgs.last.attributes['data-src'];
            }
            final h3 = value.getElementsByTagName('h3');
            amWork.title = h3.isNotEmpty ? h3.first.text.trim() : aa.text.trim();
          } else if (isUser && amWork.userLink == null) {
            amWork.userLink = href;
            final pList = value.getElementsByTagName('p');
            amWork.user = pList.isNotEmpty ? pList.first.text.trim() : aa.text.trim();
            final imgs = value.getElementsByTagName('img');
            if (imgs.isNotEmpty) {
              amWork.userImage =
                  imgs.first.attributes['src'] ?? imgs.first.attributes['data-src'];
            }
          }
        }
        if (amWork.arworkLink == null ||
            !seenArtworkLinks.add(amWork.arworkLink!)) {
          continue;
        }
        amWork.userLink ??= '';
        amWork.user ??= '';
        amWork.title ??= '';
        amWorks.add(amWork);
      } catch (_) {}
    }
  }
}

extension ElementExt on Element {
  String toTargetString() {
    return this
        .getElementsByTagName('p')
        .map((e) => e.text)
        .toList()
        .toString()
        .replaceAll('[', '')
        .replaceAll(']', '')
        .replaceAll(',', '');
  }
}
