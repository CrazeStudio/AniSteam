import 'dart:convert'; import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/api/mission_movie_api.dart';

class EmbedPlayerScreen extends StatefulWidget {
  const EmbedPlayerScreen({
    super.key,
    required this.title,
    required this.subtitle,
    required this.providers,
    this.initialIndex = 0,
  });

  final String title;
  final String subtitle;
  final List<MoviePlayerCandidate> providers;
  final int initialIndex;

  @override
  State<EmbedPlayerScreen> createState() => _EmbedPlayerScreenState();
}

class _EmbedPlayerScreenState extends State<EmbedPlayerScreen> {
  late final WebViewController _controller;
  late int _currentIndex;
  bool _isLoading = true;
  double _progress = 0;
  bool _isFullscreen = false;
  bool _showTopBar = true;
  bool _blockRedirects = true;
  int _blockedCount = 0;
  Set<String> _allowedHosts = {}; String _currentBaseUrl = ''; String _currentEmbedUrl = '';

  @override
  void initState() {
    super.initState();
    if (widget.providers.isEmpty) {
      _currentIndex = 0;
    } else {
      _currentIndex = widget.initialIndex.clamp(0, widget.providers.length - 1);
    }

    _rebuildAllowedHosts();

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) {
            if (!mounted) return;
            setState(() {
              _progress = progress / 100.0;
              _isLoading = progress < 100;
            });
          },
          onPageStarted: (_) {
            if (!mounted) return;
            setState(() {
              _isLoading = true;
            });
          },
          onPageFinished: (_) {
            _controller.runJavaScript(
              'try { window.open = function() { return null; }; } catch (_) {}',
            );
            if (!mounted) return;
            setState(() {
              _isLoading = false;
              _progress = 1.0;
            });
          },
          onNavigationRequest: (request) {
            final rawUrl = request.url.trim();
            final lower = rawUrl.toLowerCase();
            if ((_currentBaseUrl.isNotEmpty && lower == _currentBaseUrl.toLowerCase()) || (_currentEmbedUrl.isNotEmpty && lower == _currentEmbedUrl.toLowerCase())) { return NavigationDecision.navigate; } if (lower.isEmpty || lower == 'about:blank') {
              return NavigationDecision.prevent;
            }
            if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
              return NavigationDecision.prevent;
            }
            if (_blockRedirects && !_isAllowedNavigation(rawUrl)) {
              if (mounted) {
                setState(() {
                  _blockedCount++;
                });
              } else {
                _blockedCount++;
              }
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      );

    _loadCurrentProvider();
  }

  void _rebuildAllowedHosts() {
    final hosts = <String>{};
    for (final provider in widget.providers) {
      for (final raw in [provider.bestEmbedUrl, provider.embedUrl]) {
        final uri = Uri.tryParse(raw.trim());
        final host = uri?.host.toLowerCase() ?? '';
        if (host.isEmpty) continue;
        hosts.add(host);
        final parts = host.split('.');
        if (parts.length >= 2) {
          hosts.add(parts.sublist(parts.length - 2).join('.'));
        }
      }
    }
    _allowedHosts = hosts;
  }

  bool _isAllowedNavigation(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    final path = uri.path.toLowerCase();
    if (path.endsWith('.m3u8') || path.endsWith('.mp4')) {
      return true;
    }
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    for (final allowed in _allowedHosts) {
      if (host == allowed || host.endsWith('.$allowed')) {
        return true;
      }
    }
    return false;
  }

  MoviePlayerCandidate? get _activeProvider {
    if (widget.providers.isEmpty) return null;
    return widget.providers[_currentIndex];
  }

  void _loadCurrentProvider() {
    final provider = _activeProvider;
    if (provider == null) return;
    final target = provider.bestEmbedUrl.trim();
    if (target.isEmpty) return;
    final uri = Uri.tryParse(target);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
    setState(() {
      _isLoading = true;
      _progress = 0;
    });
    _currentEmbedUrl = uri.toString(); _currentBaseUrl = '${uri.scheme}://${uri.host}/'; final escaped = const HtmlEscape(HtmlEscapeMode.attribute).convert(_currentEmbedUrl); final html = '<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1.0,maximum-scale=1.0,user-scalable=no"><style>html,body{margin:0;padding:0;width:100%;height:100%;background:#000;overflow:hidden;}iframe{width:100%;height:100%;border:0;display:block;}</style><script>try{Object.defineProperty(window,"open",{value:function(){return null;},writable:false,configurable:false});}catch(_){try{window.open=function(){return null;};}catch(__){}}</script></head><body><iframe width="640" height="360" src="$escaped" frameborder="0" scrolling="0" allowfullscreen allow="autoplay; fullscreen; encrypted-media; picture-in-picture"></iframe></body></html>'; _controller.loadHtmlString(html, baseUrl: _currentBaseUrl);
  }

  void _selectProvider(int index) {
    if (index == _currentIndex || index < 0 || index >= widget.providers.length) {
      return;
    }
    setState(() {
      _currentIndex = index;
      _rebuildAllowedHosts();
    });
    _loadCurrentProvider();
  }

  Future<void> _toggleFullscreen() async {
    final next = !_isFullscreen;
    setState(() {
      _isFullscreen = next;
    });
    if (next) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeProvider;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        top: !_isFullscreen,
        bottom: !_isFullscreen,
        left: !_isFullscreen,
        right: !_isFullscreen,
        child: Column(
          children: [
            if (_showTopBar)
              Container(
                color: const Color(0xFF0E0E12),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (widget.subtitle.isNotEmpty)
                            Text(
                              widget.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Tooltip(
                      message: _blockRedirects
                          ? 'Redirect blocker ON ($_blockedCount blocked) — tap to disable'
                          : 'Redirect blocker OFF — tap to enable',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => setState(() {
                          _blockRedirects = !_blockRedirects;
                        }),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          margin: const EdgeInsets.only(right: 6),
                          decoration: BoxDecoration(
                            color: _blockRedirects
                                ? Colors.greenAccent.withValues(alpha: 0.16)
                                : Colors.white10,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: _blockRedirects
                                  ? Colors.greenAccent.withValues(alpha: 0.5)
                                  : Colors.white24,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _blockRedirects
                                    ? Icons.shield_rounded
                                    : Icons.shield_outlined,
                                size: 14,
                                color: _blockRedirects
                                    ? Colors.greenAccent
                                    : Colors.white60,
                              ),
                              if (_blockedCount > 0) ...[
                                const SizedBox(width: 4),
                                Text(
                                  '$_blockedCount',
                                  style: TextStyle(
                                    color: _blockRedirects
                                        ? Colors.greenAccent
                                        : Colors.white60,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (widget.providers.length > 1)
                      PopupMenuButton<int>(
                        tooltip: 'Switch provider',
                        color: const Color(0xFF1A1A22),
                        initialValue: _currentIndex,
                        onSelected: _selectProvider,
                        itemBuilder: (context) => [
                          for (int i = 0; i < widget.providers.length; i++)
                            PopupMenuItem<int>(
                              value: i,
                              child: Row(
                                children: [
                                  Icon(
                                    widget.providers[i].isOnline
                                        ? Icons.circle
                                        : Icons.circle_outlined,
                                    size: 10,
                                    color: widget.providers[i].isOnline
                                        ? Colors.greenAccent
                                        : Colors.white38,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      widget.providers[i].provider,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: i == _currentIndex
                                            ? Colors.white
                                            : Colors.white70,
                                        fontWeight: i == _currentIndex
                                            ? FontWeight.w600
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white10,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.white24),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.dns_rounded,
                                size: 14,
                                color: Colors.white70,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                active?.provider ?? 'Server',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                ),
                              ),
                              const Icon(
                                Icons.arrow_drop_down_rounded,
                                size: 18,
                                color: Colors.white70,
                              ),
                            ],
                          ),
                        ),
                      ),
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded, color: Colors.white),
                      tooltip: 'Reload',
                      onPressed: _loadCurrentProvider,
                    ),
                    IconButton(
                      icon: Icon(
                        _isFullscreen
                            ? Icons.fullscreen_exit_rounded
                            : Icons.fullscreen_rounded,
                        color: Colors.white,
                      ),
                      tooltip: _isFullscreen ? 'Exit Fullscreen' : 'Fullscreen',
                      onPressed: _toggleFullscreen,
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.keyboard_arrow_up_rounded,
                        color: Colors.white70,
                      ),
                      tooltip: 'Hide bar',
                      onPressed: () => setState(() => _showTopBar = false),
                    ),
                  ],
                ),
              ),
            if (_isLoading)
              LinearProgressIndicator(
                value: _progress > 0 && _progress < 1 ? _progress : null,
                minHeight: 2.5,
                backgroundColor: Colors.white12,
                color: Colors.deepPurpleAccent,
              ),
            Expanded(
              child: Stack(
                children: [
                  if (active == null)
                    const Center(
                      child: Text(
                        'No embed providers available.',
                        style: TextStyle(color: Colors.white70),
                      ),
                    )
                  else
                    WebViewWidget(controller: _controller),
                  if (!_showTopBar)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Material(
                        color: Colors.black54,
                        shape: const CircleBorder(),
                        child: IconButton(
                          icon: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: Colors.white,
                          ),
                          tooltip: 'Show controls',
                          onPressed: () => setState(() => _showTopBar = true),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
