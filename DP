// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;                                        // コンパイラバージョン指定（0.8.24系）

/// @title Digital Peculium (DP) Manager — ETH minimal version   // タイトル
/// @notice 予算付きエージェンシー（peculium）のETH最小実装      // 仕様概要
/// @dev 単一ファイル・依存なし。ERC-20やReserveVault分離は拡張可  // 実装メモ

contract DPManager {                                             // コントラクト開始
    // ------------------------------------------------------------------------
    // Errors / Events
    // ------------------------------------------------------------------------
    event Funded(address indexed consumer, uint256 amount);      // fund() 成功時の入金イベント
    event Spend(                                                  // spendETH() 成功時の支出イベント
        address indexed consumer,                                 // どの消費者の予算から
        address indexed agent,                                    // 誰（エージェント）が
        address indexed merchant,                                 // どこ（マーチャント）へ
        uint256 amount,                                           // 総支払額（fee含む）
        uint256 fee,                                              // 予約金（reserve）手数料
        uint256 merchantReceived                                  // マーチャント実受領額
    );
    event LowBalance(address indexed consumer, uint256 balance);  // 低残高通知
    event Frozen(address indexed consumer, bool on);              // 非常停止/解除通知
    event AgentAuthorized(address indexed consumer, address indexed agent, bool ok); // エージェント許可変更
    event MerchantAllowed(address indexed consumer, address indexed merchant, bool ok); // マーチャント許可変更
    event ParamsUpdated(bytes32 what);                            // パラメータ更新汎用イベント（何を変えたか）

    // ------------------------------------------------------------------------
    // Access control（簡易 Ownable）
    // ------------------------------------------------------------------------
    address public owner;                                         // オーナーアドレス（権限管理）
    modifier onlyOwner() {                                        // オーナー限定修飾子
        require(msg.sender == owner, "DP: not owner");            // 呼出元がオーナーであることを確認
        _;                                                        // 本体実行
    }

    function transferOwnership(address newOwner) external onlyOwner { // オーナー移転
        require(newOwner != address(0), "DP: zero owner");        // 0アドレスは禁止
        owner = newOwner;                                         // 新オーナー設定
        emit ParamsUpdated("owner");                              // 変更イベント
    }

    // ------------------------------------------------------------------------
    // ReentrancyGuard（内蔵）
    // ------------------------------------------------------------------------
    uint256 private _status;                                      // 再入防止状態（1=未侵入,2=侵入中）
    modifier nonReentrant() {                                     // 再入防止修飾子
        require(_status != 2, "DP: reentrancy");                  // 二重侵入禁止
        _status = 2;                                              // 侵入フラグセット
        _;                                                        // 本体実行
        _status = 1;                                              // 退出フラグセット
    }

    // ------------------------------------------------------------------------
    // 型定義（構造体）
    // ------------------------------------------------------------------------
    /// @dev ストレージパッキング最適化：uint128×2、uint64×3+bool  // ガス最適化の意図
    struct Peculium {
        uint128 balance;      // 現在残高（wei）                       // 残高（ETH wei）
        uint128 hardLimit;    // 1回あたりの厳格上限（残高と独立）       // 取引ごとの個別上限
        uint64  dailySpent;   // 当日累計（UTC日でリセット）              // 日次使用合計（wei）
        uint64  dayIndex;     // UTC基準の通日（block.timestamp/1days）   // 日替わり判定用
        uint64  lowThreshold; // 低残高しきい値（下回るSpendは禁止）      // 最低残高
        bool    frozen;       // 非常停止                                 // trueで支出全面停止
    }

    // ------------------------------------------------------------------------
    // ストレージ
    // ------------------------------------------------------------------------
    mapping(address => Peculium) private _pec;                    // 消費者アドレス ⇒ 予算状態

    mapping(address => mapping(address => bool)) public isAgent;  // consumer ⇒ agent ⇒ 許可フラグ
    mapping(address => mapping(address => bool)) public isMerchantAllowed; // consumer ⇒ merchant ⇒ 許可

    // グローバル・パラメータ（wei単位）
    uint64  public perTxCap;       // 1取引の上限（例：0.03 ETH）          // 全体共通の取引上限
    uint64  public dailyCap;       // 1日の上限（例：0.12 ETH）             // 全体共通の日次上限
    uint16  public reserveFeeBps;  // 手数料率（0〜10000=100%）             // basis points
    address public reserveVault;   // 手数料送金先（0なら手数料無効）        // feeの受け口

    // ------------------------------------------------------------------------
    // コンストラクタ
    // ------------------------------------------------------------------------
    constructor() {                                                 // デプロイ時1回だけ実行
        owner = msg.sender;                                         // デプロイヤーをオーナーに
        _status = 1;                                                // Reentrancy初期化（未侵入）
        perTxCap = 0.03 ether;                                      // 既定の取引上限
        dailyCap = 0.12 ether;                                      // 既定の日次上限
        reserveFeeBps = 0;                                          // 既定は手数料無効（罠回避）
        // reserveVault は必要時に setReserveParams() で設定           // vault未設定でも安全
    }

    // ------------------------------------------------------------------------
    // View（ゲッター）
    // ------------------------------------------------------------------------
    function pec(address consumer) external view returns (          // consumerのpeculium状態取得
        uint128 balance,                                            // 残高
        uint128 hardLimit,                                          // 個別1回上限
        uint64  dailySpent,                                         // 当日累計
        uint64  dayIndex,                                           // 日インデックス
        uint64  lowThreshold,                                       // 低残高しきい値
        bool    frozen                                              // 非常停止フラグ
    ) {
        Peculium storage p = _pec[consumer];                        // ストレージ参照取得
        return (p.balance, p.hardLimit, p.dailySpent,               // タプルで返却
                p.dayIndex, p.lowThreshold, p.frozen);
    }

    // ------------------------------------------------------------------------
    // 管理（Owner）
    // ------------------------------------------------------------------------
    function fund(address consumer) external payable onlyOwner {    // オーナーが消費者へ入金
        require(consumer != address(0), "DP: zero consumer");       // 0アドレス禁止（孤立防止）
        require(msg.value > 0, "DP: no value");                     // 0 ETH禁止
        _pec[consumer].balance += uint128(msg.value);               // 残高加算（uint128幅で格納）
        emit Funded(consumer, msg.value);                           // 入金イベント発火
    }

    function setHardLimit(address consumer, uint128 limit) external onlyOwner { // 個別1取引上限設定
        _pec[consumer].hardLimit = limit;                           // 設定反映
        emit ParamsUpdated("hardLimit");                            // 変更イベント
    }

    function setLowThreshold(address consumer, uint64 threshold) external onlyOwner { // 低残高しきい値設定
        _pec[consumer].lowThreshold = threshold;                    // 設定反映
        emit ParamsUpdated("lowThreshold");                         // 変更イベント
    }

    function setPerTxCap(uint64 cap) external onlyOwner {           // 全体の1取引上限設定
        perTxCap = cap;                                             // 設定反映
        emit ParamsUpdated("perTxCap");                             // 変更イベント
    }

    function setDailyCap(uint64 cap) external onlyOwner {           // 全体の日次上限設定
        dailyCap = cap;                                             // 設定反映
        emit ParamsUpdated("dailyCap");                             // 変更イベント
    }

    function setReserveParams(address vault, uint16 bps) external onlyOwner { // 手数料先・料率設定
        require(bps <= 10_000, "DP: bad bps");                      // 100%超は禁止
        require(vault != address(0) || bps == 0, "DP: vault required"); // 手数料有効ならvault必須
        reserveVault = vault;                                       // 送金先設定
        reserveFeeBps = bps;                                        // 料率設定
        emit ParamsUpdated("reserveParams");                        // 変更イベント
    }

    function authorizeAgent(address consumer, address agent, bool ok) external onlyOwner { // エージェント許可
        isAgent[consumer][agent] = ok;                              // 設定反映
        emit AgentAuthorized(consumer, agent, ok);                  // イベント
    }

    function allowMerchant(address consumer, address merchant, bool ok) external onlyOwner { // マーチャント許可
        isMerchantAllowed[consumer][merchant] = ok;                 // 設定反映
        emit MerchantAllowed(consumer, merchant, ok);               // イベント
    }

    function freeze(address consumer, bool on) external onlyOwner { // オーナーによる凍結/解除
        _pec[consumer].frozen = on;                                 // フラグ設定
        emit Frozen(consumer, on);                                  // イベント
    }

    // ------------------------------------------------------------------------
    // 消費者操作
    // ------------------------------------------------------------------------
    function emergencyFreeze(bool on) external {                    // 消費者本人による緊急凍結/解除
        _pec[msg.sender].frozen = on;                               // 自分のフラグ切替
        emit Frozen(msg.sender, on);                                // イベント
    }

    // ------------------------------------------------------------------------
    // エージェント決済（ETHのみ）
    // ------------------------------------------------------------------------
    function spendETH(address consumer, address merchant, uint256 amount)
        external
        nonReentrant                                               // 再入防止
    {
        require(isAgent[consumer][msg.sender], "DP: not agent");   // 呼出元が認可エージェントか
        require(isMerchantAllowed[consumer][merchant], "DP: merchant !allowed"); // マーチャント許可か
        require(merchant != address(0), "DP: zero merchant");      // 0アドレス送金禁止（バーン防止）

        Peculium storage p = _pec[consumer];                       // 対象消費者の状態取得
        require(!p.frozen, "DP: frozen");                          // 凍結中でないこと

        uint64 today = _today();                                   // 今日（UTC日）を取得
        if (p.dayIndex != today) {                                 // 日が変わったら
            p.dayIndex = today;                                    // 日付更新
            p.dailySpent = 0;                                      // 当日累計リセット
        }

        require(amount <= perTxCap, "DP: perTxCap");               // 1取引上限チェック

        uint64 amt64 = uint64(amount);                             // uint64へ縮小（perTxCapがuint64のため整合）
        require(p.dailySpent <= dailyCap - amt64, "DP: dailyCap"); // x+y<=C を y<=C-x でチェックしOF回避

        require(amount <= p.balance, "DP: balance");               // 残高チェック
        require(amount <= p.hardLimit, "DP: hardLimit");           // 個別ハード上限チェック
        require(p.balance - uint128(amount) >= p.lowThreshold, "DP: lowThreshold"); // 最低残高維持

        uint256 fee = (reserveVault != address(0) && reserveFeeBps > 0) // 手数料有効条件
            ? (amount * reserveFeeBps) / 10_000                    // 手数料計算（bps）
            : 0;                                                   // 無効なら0
        uint256 toMerchant = amount - fee;                         // マーチャント受取額

        p.balance -= uint128(amount);                              // 内部残高から差し引き（Effects）
        p.dailySpent += amt64;                                     // 当日累計に加算

        (bool ok1, ) = payable(merchant).call{value: toMerchant}("");// マーチャントへ送金（Interactions）
        require(ok1, "DP: pay merchant fail");                     // 送金成否

        if (fee > 0) {                                             // 手数料がある場合のみ
            (bool ok2, ) = payable(reserveVault).call{value: fee}("");// reserveへ送金
            require(ok2, "DP: pay reserve fail");                  // 送金成否
        }

        emit Spend(consumer, msg.sender, merchant, amount, fee, toMerchant); // 決済イベント

        if (p.balance <= p.lowThreshold) {                         // 低残高アラート条件
            emit LowBalance(consumer, p.balance);                  // アラート発火
        }
    }

    // ------------------------------------------------------------------------
    // 回収口（オーナー限定のETHスイープ）
    // ------------------------------------------------------------------------
    function sweep(address payable to, uint256 amount) external onlyOwner { // 誤送金/滞留資金の回収
        require(to != address(0), "DP: zero to");                  // 0アドレス禁止
        (bool ok, ) = to.call{value: amount}("");                  // 指定先へ送金
        require(ok, "DP: sweep fail");                             // 送金成否
    }

    // ------------------------------------------------------------------------
    // 受領保護
    // ------------------------------------------------------------------------
    receive() external payable {                                   // ネイティブ受領（直送）ハンドラ
        revert("DP: use fund()");                                  // 直接受領は禁止（経路統一）
    }
    fallback() external payable {                                  // フォールバック（未定義呼出/受領）
        revert("DP: no fallback");                                 // すべて拒否（迷入防止）
    }

    // ------------------------------------------------------------------------
    // 内部ヘルパー
    // ------------------------------------------------------------------------
    function _today() internal view returns (uint64) {             // 今日をUTC日で返す
        return uint64(block.timestamp / 1 days);                   // タイムスタンプを日単位に丸め
    }
}
