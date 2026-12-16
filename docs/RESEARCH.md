# Engram 설계 근거: 학습과학 조사

2026년 11월에 조사했어요. 가능하면 메타분석과 리뷰 논문을 먼저 봤고, 하나하나 원문 초록이나 원문을 열어서 숫자를 확인했어요. 확인하지 못한 내용은 쓰지 않았어요. 출처는 맨 아래에 있어요. 과목별(수학, 과학, 국어, 외국어, 사회·역사, 컴퓨터 공학, 의학) 복습 단계의 근거는 [SUBJECTS.md](SUBJECTS.md)에 따로 정리했어요.

## 한눈에 보기

| 공부법 | 근거 | 확인한 효과 | Engram에서 |
|---|---|---|---|
| 스스로 떠올리기 (인출 연습) | Rowland 2014 메타분석, Dunlosky 외 2013 | 다시 읽기보다 효과 g = 0.50, 피드백이 있으면 0.73 | 가리기 모드, 복습 카드, 덮고 떠올리기 |
| 시간 간격 두고 복습 | Cepeda 외 2008, Dunlosky 외 2013 | 시험이 멀수록 간격도 길게. FSRS가 자동으로 | FSRS 복습 일정 |
| 형광펜, 다시 읽기, 요약 | Dunlosky 외 2013, Ponce 외 2022 | 효용 낮음. 직접 칠한 형광펜은 기억 d = 0.36, 이해 d = 0.20 (유의하지 않음) | 칠한 곳을 그대로 두지 않고 가리기·카드로 바꿈. 지나치게 칠하면 알려 줌 |
| 덮고 떠올려 쓰기 | Karpicke & Blunt 2011 | 개념도를 그리며 정리하는 것보다 더 많이 배움 | "내 말로 정리"를 쓰는 동안 페이지를 덮음 |
| 피드백 | Butler 외 2008, Rowland 2014 | 맞혔지만 자신 없던 답이 피드백 없으면 40%, 있으면 85% 남음 | 떠올린 다음 반드시 답을 보여 줌 |
| 직접 써서 답하기 | Tauber 외 2018, Bertsch 외 2007 | 속으로만 떠올리기보다 써서 떠올리기가 d = 0.43 더 좋음. 생성 효과 0.40 SD | "써서 답하기" 복습 옵션 |
| 미리 묻기 (사전 질문) | Pan & Carpenter 2023 | 미리 물어본 내용은 d = 0.44부터 2.0 넘게 좋아짐 | 다시 읽기 전에 그 페이지·문서 카드부터 풀기 |
| 연속 재학습 (기준까지 맞히기) | Rawson·Dunlosky 연구 (요약 자료) | 세 번 맞힐 때까지 + 여러 날 반복 → 시험 성적 한 등급 이상 | 몰아보기에서 틀린 카드는 두 번 맞혀야 끝 |
| 자기 설명 | Bisra 외 2018 메타분석 | g = 0.55 (연구 64개) | 헷갈린 곳을 "설명해 보기" 카드로 |
| 섞어서 공부 (교차 학습) | Brunmair & Richter 2019 | 평균 g = 0.42, 그림 0.67, 수학 0.34, 낱말은 오히려 −0.39 | 섞어서 복습은 유지하되 폴더별 복습도 제공, 설명 문구를 정확하게 고침 |
| 정해진 휴식 | Biwer 외 2023 | 스스로 쉴 때보다 피로·산만함 적고 집중·동기 높음, 끝낸 양은 같음 | 집중 타이머 뒤 집중한 시간의 4분의 1만큼 휴식 (25분이면 6분) |
| 연속 기록 | Silverman & Barasch 2023, Lally 외 2010 | 끊긴 기록은 의욕을 떨어뜨리지만 회복할 수 있으면 덜함. 하루 빠져도 습관 형성엔 영향 적음 | 일주일에 하루는 쉬어도 연속 기록 유지 |
| 언제·어디서 할지 정하기 | Gollwitzer & Sheeran 2006 | 목표 달성에 d = 0.65 (연구 94개) | 공부 계획(요일·시간·장소) + 그 시간 알림 |
| 카드 만드는 법 | Wozniak 1999 (20가지 규칙) | 한 카드에 하나만, 빈칸, 목록 피하기, 이해 못 한 건 외우지 않기 | 긴 빈칸 카드 경고, 헷갈린 곳은 먼저 설명 |

## 기법별로 자세히

### 1. 스스로 떠올리기가 가장 강력해요

Dunlosky 외(2013)는 학생들이 많이 쓰는 공부법 10가지를 검토해서, **스스로 시험 보기**와 **나눠서 공부하기**만 "효용 높음"으로 평가했어요. 형광펜·밑줄, 다시 읽기, 요약은 "효용 낮음"이었어요.

Rowland(2014)의 메타분석에서 떠올리기 연습은 다시 공부하기보다 평균 g = 0.50 더 효과가 있었고, 떠올린 뒤 정답을 확인하는 피드백이 있으면 0.73, 없으면 0.39였어요. 그런데 Karpicke, Butler, Roediger(2009)의 설문에서는 대학생 대부분이 노트나 교과서를 반복해서 다시 읽고, 스스로 시험 보는 학생은 적었어요.

**그래서 Engram은** 공부의 기본 동작을 "칠하기 → 가리기 → 떠올리기 → 확인"으로 만들었어요. 학생이 원래 하는 행동(칠하기)을 막지 않고, 그걸 떠올리기 연습의 재료로 바꾸는 방식이에요.

### 2. 피드백은 틀렸을 때만 필요한 게 아니에요

Butler, Karpicke, Roediger(2008)에서 자신 없이 맞힌 답은 피드백이 없으면 나중에 40% 정도만 남았지만, 피드백을 주면 85% 정도 남았어요. 맞혔더라도 정답을 확인하는 게 중요해요.

**그래서 Engram은** 복습 카드, 가리기 모드, 덮고 떠올리기 모두 떠올린 다음 정답을 꼭 보여 줘요. 가리기 모드에서 가림막을 열면 "기억났어요 / 몰랐어요"를 바로 고를 수 있게 해서, 확인한 결과가 복습 일정에 들어가요.

### 3. 간격은 시험까지 남은 기간에 맞춰야 해요

Cepeda 외(2008)는 1,350명 넘게 참가한 연구에서 복습 간격의 최적값이 시험까지 남은 기간에 따라 달라진다는 걸 보였어요. 시험이 1주 뒤면 간격은 그 기간의 20~40%, 1년 뒤면 5~10% 정도가 좋았어요. 사람이 매번 계산하기 어려워서 Engram은 FSRS 알고리즘에 맡겨요.

v0.8부터는 FSRS-6(매개변수 21개, 기본값)를 써요. 공개된 구현(py-fsrs 6.3.4)과 같은 값이 나오는지 테스트로 확인해요. FSRS-4.5와 다른 점은 이래요.

- 잊어버리는 곡선의 모양(감쇠)을 매개변수로 정해요. FSRS-4.5는 고정값이었어요.
- 같은 날 다시 본 카드는 단기 안정도로 따로 계산해요. 익히는 중에 "보통"을 눌렀는데 안정도가 줄어드는 일이 없어요.
- 익히는 단계(1분 → 10분)와 다시 익히는 단계(10분)를 일정 안에서 다뤄요.
- 간격에 작은 흔들림을 줘서 같은 날 만든 카드가 같은 날에 몰리지 않게 해요. 흔들림은 카드마다 정해져 있어서 같은 카드를 같은 횟수에 풀면 늘 같은 날이 나와요.

예전 카드는 처음 켤 때 남아 있는 복습 기록으로 FSRS-6 기억 상태를 다시 계산하고, 기록이 모자라면 예전 값을 그대로 옮겨요. 다음 복습 날짜는 바꾸지 않아요.

FSRS는 기본 목표 기억률이 0.9이고, 0.8~0.9를 권장해요. 목표를 높이면 간격이 짧아져서 하루 복습량이 늘어나요. Engram 설정에서 목표를 높이면 이 점을 바로 알려 줘요.

### 4. 형광펜만으로는 부족해요

Ponce, Mayer, Méndez(2022)의 메타분석에서 학생이 직접 칠한 형광펜은 기억에는 d = 0.36 도움이 됐지만, 이해에는 d = 0.20으로 뚜렷한 효과가 없었어요. 대학생에게는 효과가 있었지만(d = 0.39) 초·중·고 학생에게는 뚜렷하지 않았어요(d = 0.24). 같은 연구에서 선생님이 표시해 준 형광펜(d = 0.44)이 더 나았던 건, 무엇을 칠할지 고르는 게 어렵다는 뜻으로 볼 수 있어요.

**그래서 Engram은**
- 핵심·정의로 칠하면 곧바로 빈칸 카드가 되고, 가리기 모드로 떠올리기 연습에 쓰여요.
- 한 페이지에서 너무 많이 칠하면 "다 칠하면 중요한 게 안 보여요"라고 알려 줘요.
- 빈칸이 너무 길면 "핵심 낱말만 칠해 보세요"라고 알려 줘요.

### 5. 책을 보면서 정리하면 아는 느낌만 생겨요

Koriat & Bjork(2005)는 공부할 때 눈앞에 있는 정보가 시험 때는 없다는 걸 사람들이 잘 고려하지 못해서, 실제보다 잘 안다고 느낀다고 설명했어요(아는 느낌의 착각). Kornell & Bjork(2008)에서는 간격을 둔 공부가 실제로 더 좋았는데도(61% 대 35%), 참가자의 78%가 몰아서 공부한 게 같거나 더 좋았다고 답했어요.

Karpicke & Blunt(2011)에서는 자료를 보지 않고 떠올려 쓰는 연습이 개념도를 그리며 정리하는 것보다 이해·추론 문제에서도 더 효과가 있었어요.

**그래서 Engram은** "내 말로 정리"를 쓰는 동안 페이지를 덮어요. 다 쓰고 나면 그 페이지에서 칠한 곳을 하나씩 보여 주면서 떠올렸는지 체크하게 하고, 놓친 것은 바로 카드로 풀 수 있게 했어요. 요약(효용 낮음)을 떠올리기 연습(효용 높음)으로 바꾸는 장치예요.

### 6. 속으로 떠올리기보다 써 보기

Tauber 외(2018)는 용어 정의를 배울 때 답을 직접 써서 떠올리는 쪽이 속으로만 떠올리는 쪽보다 나았다고 보고했어요(이어서 한 메타분석 d = 0.43). 써야 끝까지 떠올리게 되기 때문이라고 봐요. 직접 만들어 낸 정보가 읽기만 한 것보다 오래 남는 생성 효과도 평균 0.40 SD예요(Bertsch 외 2007, 연구 86개).

**그래서 Engram은** 복습에 "써서 답하기"를 켤 수 있게 했어요. 빈칸 카드는 쓴 답과 정답을 비교해 줘요. 시간이 없을 땐 끄고 속으로 떠올려도 돼요.

### 7. 다시 읽기 전에 먼저 물어보기

Pan & Carpenter(2023)는 배우기 전에 질문부터 받으면(사전 질문), 그 질문에 해당하는 내용이 하루 이상 지난 뒤에도 d = 0.44부터 2.0 넘게까지 더 잘 기억된다고 정리했어요. 단, 질문하지 않은 내용까지 좋아지는지는 연구마다 달랐고, 단순한 사실·개념에 더 잘 맞는다고 했어요.

**그래서 Engram은** 카드가 있는 문서를 오랜만에(6시간 넘게 지나서) 다시 열면 "읽기 전에 먼저 떠올려 볼까요?"를 묻고, 정리 패널에서 그 페이지 카드만 먼저 풀어 볼 수 있게 했어요. 복습할 카드가 있으면 그걸 풀고, 없으면 지난번에 읽은 곳 카드로 몸풀기 퀴즈(일정에 영향 없음)를 내요.

### 8. 기준까지 맞히고, 여러 날에 걸쳐 다시

Rawson과 Dunlosky가 연구한 연속 재학습은, 한 번에 여러 번 맞힐 때까지 연습하고 그걸 며칠에 걸쳐 반복하는 방법이에요. 요약 자료에 따르면 세 번 맞힐 때까지 연습하고 3주 동안 6번 반복했을 때 시험 성적이 한 등급 넘게 올랐고, 반복할수록 연습 시간은 줄었어요.

**그래서 Engram은** 몰아보기에서 틀린 카드는 두 번 맞혀야 끝나게 했어요. 평소 복습은 FSRS가 여러 날에 걸쳐 다시 보여 줘요.

### 9. 헷갈리면 먼저 설명해 보기

Bisra 외(2018)는 64개 연구를 모아 자기 설명을 시키면 g = 0.55 효과가 있다고 보고했어요. 정해진 보기에서 고르기보다 자유롭게 설명하는 쪽이 나을 가능성이 있었고, 내가 뭘 모르는지를 설명하는 것보다 내용 자체를 설명하는 게 효과가 컸어요. Wozniak의 카드 작성 규칙 첫째도 "이해하지 못한 건 외우지 마라"예요.

**그래서 Engram은** "모르겠음"으로 칠한 곳 옆에 "설명해 보기" 버튼을 붙였어요. 누르면 그 부분을 내 말로 설명하는 질문 카드를 만들어요.

### 10. 섞어서 복습은 비슷한 걸 구별할 때 효과적이에요

Brunmair & Richter(2019) 메타분석에서 섞어서 공부하기는 평균 g = 0.42였지만, 그림(0.67)과 수학(0.34)에서 효과가 있었고, 낱말 학습에서는 오히려 몰아서 하는 게 나았어요(−0.39). 설명문에서는 뚜렷하지 않았어요.

**그래서 Engram은** 전체 복습은 계속 섞되, 홈 설명을 "비슷한 개념을 구별해야 할 때 특히 도움이 돼요"로 정확하게 고쳤고, 과목(폴더)별로만 복습하는 방법도 그대로 둬요.

### 11. 좋은 카드는 짧아요

Wozniak의 20가지 규칙은 한 카드에 하나만 묻기(최소 정보 원칙), 빈칸 활용, 목록·집합 피하기, 그림 쓰기, 이해 먼저를 강조해요.

**그래서 Engram은** 빈칸이 길면 고치라고 알려 주고, 자주 틀리는 카드는 쪼개거나 이유를 붙이라고 안내해요. 그림 가리개 카드는 같은 페이지의 다른 가리개도 회색으로 함께 가려서, 옆 이름표가 단서가 되지 않게 했어요.

### 12. 정해진 휴식이 덜 지치게 해요

Biwer 외(2023)는 대학생 87명이 실제 공부하는 날을 비교했어요. 24분 공부, 6분 휴식처럼 정해서 쉰 학생들이 스스로 쉬는 시간을 정한 학생보다 피로와 산만함이 적고 집중과 동기가 높았어요. 끝낸 양은 같았어요.

**그래서 Engram은** 집중 타이머가 끝나면 퀴즈와 함께 휴식을 고를 수 있게 했어요. 쉬는 시간은 이 연구의 24분·6분, 12분·3분 비율을 따라 집중한 시간의 4분의 1이에요 (25분 집중이면 6분).

### 13. 습관, 연속 기록, 계획

- Lally 외(2010)에서 습관이 자동으로 되기까지 평균 66일(18~254일)이 걸렸고, 하루 빠진 건 거의 영향이 없었어요.
- Silverman & Barasch(2023)는 기록이 끊겨 보이면 이후 참여가 줄어들지만, 끊긴 기록을 회복할 수 있으면 그 손해가 줄어든다고 보고했어요.
- Gollwitzer & Sheeran(2006) 메타분석(94개 검증)에서 "언제, 어디서, 어떻게"를 미리 정하면 목표 달성에 d = 0.65 효과가 있었어요.

**그래서 Engram은** 일주일에 하루는 쉬어도 연속 기록이 이어지게 했고(쉰 날은 세지 않아요), 설정의 "계획" 탭에서 요일·시간·장소(예: 평일 오후 9시, 내 책상)를 정하면 홈에 보여 주고 그 시간에 알림을 보내요.

## 한계와 주의

- **복잡한 문제 풀이:** van Gog & Sweller(2015)는 학습 자료가 복잡할수록(서로 얽힌 요소가 많을수록) 시험 효과가 줄거나 없어질 수 있다고 했어요. 수학·물리 풀이는 카드로 외우기보다, 질문 카드에 풀이 과정을 적고 스스로 설명하는 쪽이 맞아요.
- **실험실과 실제는 달라요:** 효과 크기는 대부분 통제된 실험에서 나왔어요. 실제 공부에서는 더 작을 수 있어요.
- **연속 기록, 알림, 목표 같은 동기 장치는** 학습 자체보다 꾸준함을 돕는 장치예요. 숫자를 채우는 게 목적이 되지 않게, 연속 기록은 떠올리기(복습, 가리기 확인, 덮고 쓰기)를 한 날만 세요. 다시 읽기만 한 날은 세지 않아요.

## 1.0을 위한 추가 조사

2026년 12월에 [ROADMAP.md](ROADMAP.md)를 짜면서 더 조사했어요. 이전처럼 메타분석과 리뷰를 먼저 봤지만, 이번에는 초록과 요약 자료로 확인한 게 많아요. 원문 숫자를 대조하지 못한 건 "원문 확인 필요"로 적었어요.

| 주제 | 근거 | 확인한 내용 | 로드맵에서 |
|---|---|---|---|
| 교실에서 보는 퀴즈 | Yang 외 2021 메타분석 | 연구 222개, 학생 48,478명에서 g ≈ 0.50 | iPhone 복습, 짧고 잦은 복습 |
| 배운 것 옮겨 쓰기 (전이) | Pan & Rickard 2018 메타분석 | 효과 크기 192개, 평균 d ≈ 0.40. 풀이가 있는 문제에서 큼 | 문제 카드, 응용 질문 |
| 수학 섞어서 연습하기 | Rohrer 외 2020 RCT | 중1 54학급, 61% 대 38%, d = 0.83 | 문제 카드를 유형별로 섞어 내기 |
| 확신했던 오답 | Butterfield & Metcalfe 2001 이후 | 확신한 오답이 피드백 뒤 더 잘 고쳐짐. 교실에서도 나타남. 다시 시험하지 않으면 일주일 뒤 되돌아오기도 함 | 확신도 고르기, 세션 안에서 한 번 더 |
| 지연 판단 | 지연 판단 메타분석 (Rhodes & Tauber 2011로 보임) | 상대 정확도 g = 0.93, 기억 자체는 g = 0.08 (원문 확인 필요) | "내일 얼마나 기억날까?" |
| 전문성 역전 | Kalyuga 2007 리뷰 | 초보자에게 도움이 되는 안내가 숙련자에게는 방해가 됨 | 프로필별 기본값, 안내 줄여 가기 |
| 그려서 배우기 | 2018년 이후 메타분석들 | 요약보다 나음. 안내 없이 그리면 부담이 커서 안내가 필요 | iPad 그려서 떠올리기 |
| 게임화 | Sailer & Homner 2020 메타분석 | 인지 g = .49, 동기 g = .36. 행동 효과는 사회적 상호작용이 있을 때 커짐 | 랭킹은 1.0에 넣지 않음 |
| 폰 사용 | 2024~2025 메타분석들 | 성적과 작은 음의 상관 (대학생 45개 연구 r = −0.12, 원문 확인 필요). 앱 차단의 성적 효과는 직접 증거를 못 찾음 | 앱 차단 대신 집중 모드 필터 |
| AI 가드레일 | Bastani 외 2025 (PNAS) | 제한 없는 GPT: 연습 +48%, AI 없는 시험 −17%. 제한한 튜터: 손해 없음 | 답을 바로 주는 채팅 없음 |
| 잘 설계한 AI 튜터 | Kestin 외 2025 (Sci Rep) | 교수법대로 만든 AI 튜터가 수업 시간 능동 학습보다 학습 향상 중앙값이 2배 넘음 | 떠올린 뒤 빠진 점 짚기 |
| AI가 만든 카드 | 소규모 연구들 | 품질은 사람이 만든 것과 비슷하다는 보고가 있지만 결과가 엇갈림. 학습자는 고칠 수 있는 결과를 원함 | AI는 후보만, 사람이 고르고 고침 |

### AI는 대신 해 주지 않게

Bastani 외(2025)는 고등학생 약 1,000명에게 수학 연습 때 GPT를 쓰게 했어요. 일반 ChatGPT 같은 화면을 쓴 학생은 연습 점수가 48% 올랐지만, AI 없이 본 시험에서는 아무것도 안 쓴 학생보다 17% 낮았어요. 기록을 보면 대부분 정답을 그냥 물어봤어요. 배움을 지키도록 프롬프트를 짠 튜터는 연습 점수가 127% 올랐고, 시험 점수 손해는 없었어요.

Kestin 외(2025)는 대학 물리 수업에서, 수업과 같은 교수법을 따르도록 만든 AI 튜터와 수업 시간 능동 학습을 비교했어요. AI 튜터 쪽의 학습 향상 중앙값이 두 배를 넘었어요. 다만 한 학교, 한 과목이었고 연구자가 튜터를 직접 만들었어요.

**그래서 Engram은** AI를 답을 주는 데가 아니라 질문 후보를 만들고, 내가 먼저 떠올려 쓴 답에서 빠진 점을 짚는 데만 써요. 후보는 늘 원문 쪽을 근거로 달고, 카드로 만들지는 사람이 골라요. 직접 만들수록 더 오래 남는 생성 효과(Bertsch 외 2007)도 살리려는 거예요.

### 확신했던 오답은 다시 물어보기

Butterfield와 Metcalfe(2001)는 확신하고 틀린 답이 피드백을 받은 뒤 오히려 더 잘 고쳐진다는 걸 보였어요(과잉 교정 효과). 예상 밖의 정답에 더 주의를 기울이기 때문이라고 봐요. 2018년 교실 연구에서도 같은 효과가 나왔어요. 그런데 일주일 뒤에는 고쳤던 오답이 다시 나오기도 했어요.

**그래서 Engram은** 정답을 보기 전에 확신도를 고를 수 있게 하고, 확신했는데 틀린 카드는 같은 세션 안에서 한 번 더 물어볼 계획이에요.

### 사람마다 다르게 시작하기

Kalyuga(2007)는 학습자가 아는 게 많아질수록 가장 효과적인 교수 방법이 바뀐다고 정리했어요(전문성 역전 효과). 초보자에게는 자세한 안내가 도움이 되지만, 이미 아는 사람에게는 같은 안내가 군더더기가 되어 오히려 방해해요.

**그래서 Engram은** 처음 켤 때 짧은 설문으로 학년, 목표, 간격 복습 경험을 묻고, 그에 맞는 기본값과 안내 수준으로 시작할 계획이에요. 쓰면서 복습 기록이 쌓이면 안내를 줄여요.

## 출처

### 1.0을 위한 추가 조사 출처

- Yang 외 (2021), Testing (quizzing) boosts classroom learning: A systematic and meta-analytic review. [PubMed](https://www.pubmed.gov/33683913/)
- Pan & Rickard (2018), Transfer of test-enhanced learning: Meta-analytic review and synthesis. [PDF](https://sc-pan.github.io/pdf/PR_2018.pdf)
- Rohrer, Dedrick, Hartwig & Cheung (2020), A randomized controlled trial of interleaved mathematics practice. [IES 요약](https://ies.ed.gov/use-work/awards/efficacy-study-interleaved-mathematics-practice)
- Butterfield & Metcalfe (2001) 이후 과잉 교정 효과 연구. [관련 논문](https://pmc.ncbi.nlm.nih.gov/articles/PMC4036076), [일주일 지속](https://pubmed.ncbi.nlm.nih.gov/21989771/), [교실 연구](https://pubmed.ncbi.nlm.nih.gov/29781391/)
- 지연 판단 메타분석 (Rhodes & Tauber 2011로 보임). [요약](https://peeref.com/works/15204246)
- Kalyuga (2007), Expertise reversal effect and its implications for learner-tailored instruction. [Springer](https://link.springer.com/article/10.1007%2Fs10648-007-9054-3)
- 그려서 배우기 메타분석. [Springer 1](https://link.springer.com/article/10.1007/s10648-025-10067-7), [Springer 2](https://link.springer.com/article/10.1007/s10648-025-10026-2)
- Sailer & Homner (2020), The gamification of learning: A meta-analysis. [Springer](https://link.springer.com/article/10.1007/s10648-019-09498-w)
- 폰 사용과 성적 메타분석. [PubMed](https://pubmed.ncbi.nlm.nih.gov/40795445/)
- Bastani 외 (2025), Generative AI without guardrails can harm learning. [Wharton 요약](https://knowledge.wharton.upenn.edu/article/without-guardrails-generative-ai-can-harm-education/), [SSRN](https://papers.ssrn.com/abstract=4895486)
- Kestin 외 (2025), AI tutoring outperforms in-class active learning. [PMC](https://pmc.ncbi.nlm.nih.gov/articles/PMC12179260/)
- AI가 만든 연습 문제와 카드: [arXiv 2507.05629](https://arxiv.org/html/2507.05629v2), [arXiv 2503.18995](https://arxiv.org/pdf/2503.18995), [SmartFlash](https://arxiv.org/pdf/2602.14431)
- 의대생 Anki 사용 조사. [PMC](https://www.ncbi.nlm.nih.gov/pmc/articles/PMC12662189/)

### 이전 조사 출처

- Dunlosky 외 (2013), Improving Students' Learning With Effective Learning Techniques. [APS 보도자료](https://www.psychologicalscience.org/news/releases/which-study-strategies-make-the-grade.html)
- Rowland (2014), The effect of testing versus restudy on retention: A meta-analytic review. [PDF](https://courseware.epfl.ch/assets/courseware/v1/fdde2f0aa590bf3b1324077a6bf1540c/asset-v1%3AEPFL%2BDEMO%2B2020%2Btype%40asset%2Bblock/Rowland2014-meta-analysis.pdf)
- Karpicke & Blunt (2011), Retrieval practice produces more learning than elaborative studying with concept mapping. [PubMed](https://pubmed.ncbi.nlm.nih.gov/21252317/)
- Karpicke, Butler & Roediger (2009), Metacognitive strategies in student learning. [PubMed](https://pubmed.ncbi.nlm.nih.gov/19358016/)
- Cepeda 외 (2008), Spacing effects in learning: A temporal ridgeline of optimal retention. [PubMed](https://pubmed.ncbi.nlm.nih.gov/19076480/)
- Ponce, Mayer & Méndez (2022), Effects of learner-generated highlighting and instructor-provided highlighting on learning from text. [Springer](https://link.springer.com/10.1007/s10648-021-09654-1)
- Kornell & Bjork (2008), Learning concepts and categories: Is spacing the "enemy of induction"? [PDF](https://www.gwern.net/docs/spaced-repetition/2008-kornell.pdf)
- Koriat & Bjork (2005), Illusions of competence in monitoring one's knowledge during study. [초록](https://cris.haifa.ac.il/en/publications/illusions-of-competence-in-monitoring-ones-knowledge-during-study/)
- Butler, Karpicke & Roediger (2008), Correcting a metacognitive error. [PDF](https://learninglab.psych.purdue.edu/downloads/2008/2008_Butler_Karpicke_Roediger_JEPLMC.pdf)
- Tauber 외 (2018), Does covert retrieval benefit learning of key-term definitions? [초록](https://profiles.wustl.edu/en/publications/does-covert-retrieval-benefit-learning-of-key-term-definitions/)
- Bertsch 외 (2007), The generation effect: A meta-analytic review. [PDF](https://mcdaniel97.github.io/Publications/Bertsch%20et%20al.%202007.pdf)
- Pan & Carpenter (2023), Prequestioning and pretesting effects: A review. [Springer](https://link.springer.com/10.1007/s10648-023-09814-5)
- 연속 재학습 요약 (Rawson·Dunlosky 연구). [요약 자료](https://sites.google.com/view/efratfurst/successive-relearning)
- Bisra 외 (2018), Inducing self-explanation: A meta-analysis. [BPS 요약](https://bps.org.uk/research-digest/self-explanation-powerful-learning-technique-according-meta-analysis-64-studies)
- Brunmair & Richter (2019), Similarity matters: A meta-analysis of interleaved learning. [PubMed](https://pubmed.ncbi.nlm.nih.gov/31556629/)
- Biwer 외 (2023), Understanding effort regulation: Comparing "Pomodoro" breaks and self-regulated breaks. [초록](https://cris.maastrichtuniversity.nl/en/publications/understanding-effort-regulation-comparing-pomodoro-breaks-and-sel)
- Silverman & Barasch (2023), On or off track: How (broken) streaks affect consumer decisions. [소개](https://www.colorado.edu/business/faculty-research/2023/04/19/or-track-how-broken-streaks-affect-consumer-decisions)
- Lally 외 (2010), How are habits formed. [BPS 요약](https://bps.org.uk/research-digest/how-form-habit)
- Gollwitzer & Sheeran (2006), Implementation intentions and goal achievement: A meta-analysis. [초록](https://kops.uni-konstanz.de/entities/publication/2e749bfb-8533-437c-8203-7e788c910c5f)
- Wozniak (1999), 20 rules of knowledge formulation. [SuperMemo](https://supermemo.guru/wiki/20_rules_of_knowledge_formulation)
- FSRS: [The optimal retention](https://github.com/open-spaced-repetition/fsrs4anki/wiki/The-optimal-retention), [fsrs4anki README](https://github.com/Expertium/fsrs4anki)
- van Gog & Sweller (2015), Not new, but nearly forgotten: The testing effect decreases or even disappears as the complexity of learning materials increases. [Springer](https://link.springer.com/article/10.1007/s10648-015-9310-x)
