# REA Player — NAS All-Format Video Player (Android / iOS)

별도의 중계 서버 설치 없이 스마트폰에서 NAS에 직접 연결해 **모든 동영상 포맷과 자막을 스트리밍 재생**하는 Flutter 기반 모바일 플레이어입니다.

## 주요 기능

- **NAS 원격 프로토콜 지원**: `SMB (SMB2/SMB3)`, `WebDAV (HTTP/HTTPS)`, `SFTP (비밀번호 · SSH 개인키)`
- **내부 LAN + 외부망(DDNS) 자동 전환**: 서버별 내부 IP와 외부 DDNS 주소를 함께 등록할 수 있으며, 연결 실패 시 자동으로 보조 주소로 전환(failover)됩니다. 개인 NAS용 자가 서명 SSL 인증서 허용 옵션도 제공합니다.
- **내장 올포맷 재생 엔진 (`libmpv` + `FFmpeg`)**: `MKV`, `AVI`, `MP4`, `HEVC(H.265)`, `H.264`, `VP9`, `AV1`, `MOV`, `TS/M2TS`, `FLV`, `WMV` 등 대부분의 코덱과 다중 오디오 트랙을 기기에서 직접 재생합니다.
- **플레이어 프로 제스처 & 편의 기능**:
  - 화면 왼쪽 상·하 드래그: 네이티브 화면 밝기 조절 / 오른쪽 상·하 드래그: 음량 조절
  - 화면 좌·우 드래그: 정밀 타임라인 탐색 / 길게 누르기: 임시 2.0x 배속 / 좌·우 더블탭: ±10초 이동
  - 재생 중 에피소드 목록 드로어, 5초 카운트다운 **자동 다음 화 재생**, **A-B 구간 반복**, 화면 잠금
- **내장 로컬 HTTP Range 프록시**: `SMB` / `SFTP` / 인증 WebDAV 스트림을 `127.0.0.1` HTTP Range 스트림으로 중계해 대용량 4K 영상에서도 빠른 탐색(시킹)이 가능합니다.
- **자막 지원 (`SRT`, `SMI`, `ASS/SSA`, `VTT`, 영상 내장 자막)**:
  - 같은 NAS 폴더의 외부 자막 자동 탐색 및 우선순위 매칭
  - 한국어 `CP949 / EUC-KR` 및 `UTF-8 / UTF-16` 인코딩 자동 감지, `.smi` → `.srt` 실시간 변환
  - 자막 색상(5종), 글자 크기, 배경 투명도, 하단 위치, 싱크(`±0.5s`) 실시간 커스터마이징
- **탐색 · 썸네일 · 이어보기 · 즐겨찾기**:
  - 폴더 트리 탐색, **그리드 / 리스트 보기 전환**, 검색, 정렬(이름순/최신순/용량순), 동영상 필터
  - 자주 보는 NAS 폴더 **홈 즐겨찾기 핀 고정**
  - SQLite 기반 시청 기록 및 자동 이어보기, 재생 프레임 자동 썸네일 캐시
- **계정 로그인 및 암호화 저장**:
  - Salted SHA-256 로컬 계정 로그인(또는 게스트 모드)
  - `flutter_secure_storage`(Android Keystore / iOS Keychain)로 NAS 비밀번호와 SSH 키 암호화 보관

## 빌드 및 실행 방법

### 테스트 및 분석
```bash
flutter pub get
flutter analyze
flutter test
```

### Android APK 빌드
```bash
flutter build apk --release
# 생성 위치: build/app/outputs/flutter-apk/app-release.apk
```

### iOS 빌드 (macOS + Xcode 필요)
```bash
flutter build ios --release
```
