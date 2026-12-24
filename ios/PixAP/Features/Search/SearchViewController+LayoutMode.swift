import UIKit

extension SearchViewController {
    func makeSuggestionTableView(isPad pad: Bool) -> UITableView {
        // 用户决策：搜索页输入态在 iPhone 与 iPad 均采用悬浮液态玻璃卡片承载搜索历史与联想，保留底层热搜可见。
        let tv = UITableView(frame: .zero, style: .plain)
        tv.translatesAutoresizingMaskIntoConstraints = false
        tv.backgroundColor = .clear
        tv.dataSource = self
        tv.delegate = self
        tv.rowHeight = 46
        tv.estimatedRowHeight = 46
        tv.sectionHeaderTopPadding = 0
        tv.keyboardDismissMode = .none
        tv.contentInsetAdjustmentBehavior = .never
        tv.contentInset = .zero
        tv.scrollIndicatorInsets = .zero
        tv.separatorColor = UIColor.separator.withAlphaComponent(0.32)
        tv.separatorInset = UIEdgeInsets(top: 0, left: 48, bottom: 0, right: 16)
        return tv
    }

    func installModeHierarchy(isPad pad: Bool) {
        NSLayoutConstraint.deactivate(modeLayoutConstraints)
        NSLayoutConstraint.deactivate(searchRowModeConstraints)
        modeLayoutConstraints.removeAll()
        searchRowModeConstraints.removeAll()

        phoneTitleTopConstraint = nil
        searchRowTopConstraint = nil
        phoneCancelWidthConstraint = nil
        phoneCancelLeadingConstraint = nil
        padTableHeightConstraint = nil
        padPopoverVisible = false

        tableView.removeFromSuperview()
        phoneTitleLabel.removeFromSuperview()
        phoneCancelButton.removeFromSuperview()
        padDismissBackdrop.removeFromSuperview()
        padPopoverCard.removeFromSuperview()
        searchRowContainer.removeFromSuperview()

        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        waterfall.columnSpacing = spacing
        waterfall.rowSpacing = spacing
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: pad)
        waterfall.sectionInsets = UIEdgeInsets(top: 4, left: side, bottom: 8, right: side)
        errorStateTopConstraint?.constant = pad ? Self.padHeaderTotalHeight : Self.phoneHeaderTotalHeight

        tableView = makeSuggestionTableView(isPad: pad)
        let safe = view.safeAreaLayoutGuide

        if pad {
            padDismissBackdrop.alpha = 0
            padDismissBackdrop.isHidden = true
            padPopoverCard.alpha = 0
            padPopoverCard.isHidden = true
            collectionView.isHidden = false
            collectionView.alpha = 1

            searchRowModeConstraints = [
                searchCapsule.leadingAnchor.constraint(equalTo: searchRowContainer.leadingAnchor),
                searchCapsule.trailingAnchor.constraint(equalTo: cameraButton.leadingAnchor, constant: -10),
                searchCapsule.topAnchor.constraint(equalTo: searchRowContainer.topAnchor),
                searchCapsule.bottomAnchor.constraint(equalTo: searchRowContainer.bottomAnchor),

                cameraButton.trailingAnchor.constraint(equalTo: searchRowContainer.trailingAnchor),
                cameraButton.centerYAnchor.constraint(equalTo: searchRowContainer.centerYAnchor),
                cameraButton.widthAnchor.constraint(equalToConstant: 48),
                cameraButton.heightAnchor.constraint(equalToConstant: 48),
            ]
            NSLayoutConstraint.activate(searchRowModeConstraints)

            padPopoverCard.contentView.addSubview(tableView)
            view.addSubview(padDismissBackdrop)
            view.addSubview(padPopoverCard)
            view.addSubview(searchRowContainer)

            let preferredWidth = searchRowContainer.widthAnchor.constraint(equalToConstant: 520)
            preferredWidth.priority = .defaultHigh
            let dynamicTableHeight = tableView.heightAnchor.constraint(equalToConstant: 0)
            dynamicTableHeight.priority = .defaultHigh
            padTableHeightConstraint = dynamicTableHeight

            modeLayoutConstraints = [
                searchRowContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: 10),
                searchRowContainer.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                searchRowContainer.heightAnchor.constraint(equalToConstant: 48),
                preferredWidth,
                searchRowContainer.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -32),

                padDismissBackdrop.topAnchor.constraint(equalTo: view.topAnchor),
                padDismissBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                padDismissBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                padDismissBackdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                padPopoverCard.topAnchor.constraint(equalTo: searchRowContainer.bottomAnchor, constant: 10),
                padPopoverCard.centerXAnchor.constraint(equalTo: searchRowContainer.centerXAnchor),
                padPopoverCard.widthAnchor.constraint(equalTo: searchRowContainer.widthAnchor),
                padPopoverCard.heightAnchor.constraint(lessThanOrEqualToConstant: 420),
                padPopoverCard.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -16),

                tableView.topAnchor.constraint(equalTo: padPopoverCard.contentView.topAnchor, constant: 6),
                tableView.leadingAnchor.constraint(equalTo: padPopoverCard.contentView.leadingAnchor),
                tableView.trailingAnchor.constraint(equalTo: padPopoverCard.contentView.trailingAnchor),
                tableView.bottomAnchor.constraint(equalTo: padPopoverCard.contentView.bottomAnchor, constant: -6),
                dynamicTableHeight,
            ]
            NSLayoutConstraint.activate(modeLayoutConstraints)
        } else {
            phoneCancelButton.alpha = 0
            phoneCancelButton.isHidden = true
            searchRowContainer.addSubview(phoneCancelButton)

            let cancelWidth = phoneCancelButton.widthAnchor.constraint(equalToConstant: 0)
            let cancelLead = phoneCancelButton.leadingAnchor.constraint(equalTo: cameraButton.trailingAnchor, constant: 0)
            phoneCancelWidthConstraint = cancelWidth
            phoneCancelLeadingConstraint = cancelLead

            searchRowModeConstraints = [
                searchCapsule.leadingAnchor.constraint(equalTo: searchRowContainer.leadingAnchor),
                searchCapsule.trailingAnchor.constraint(equalTo: cameraButton.leadingAnchor, constant: -8),
                searchCapsule.topAnchor.constraint(equalTo: searchRowContainer.topAnchor),
                searchCapsule.bottomAnchor.constraint(equalTo: searchRowContainer.bottomAnchor),

                cameraButton.centerYAnchor.constraint(equalTo: searchRowContainer.centerYAnchor),
                cameraButton.widthAnchor.constraint(equalToConstant: 44),
                cameraButton.heightAnchor.constraint(equalToConstant: 44),

                cancelLead,
                phoneCancelButton.trailingAnchor.constraint(equalTo: searchRowContainer.trailingAnchor),
                phoneCancelButton.centerYAnchor.constraint(equalTo: searchRowContainer.centerYAnchor),
                phoneCancelButton.heightAnchor.constraint(equalToConstant: 42),
                cancelWidth,
            ]
            NSLayoutConstraint.activate(searchRowModeConstraints)

            padDismissBackdrop.alpha = 0
            padDismissBackdrop.isHidden = true
            padPopoverCard.alpha = 0
            padPopoverCard.isHidden = true
            collectionView.isHidden = false
            collectionView.alpha = 1
            phoneTitleLabel.alpha = 1
            padPopoverCard.contentView.addSubview(tableView)
            view.addSubview(padDismissBackdrop)
            view.addSubview(padPopoverCard)
            view.addSubview(phoneTitleLabel)
            view.addSubview(searchRowContainer)

            let titleTop = phoneTitleLabel.topAnchor.constraint(equalTo: safe.topAnchor, constant: Self.phoneTitleExpandedTop)
            let rowTop = searchRowContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: Self.phoneCapsuleExpandedTop)
            let dynamicTableHeight = tableView.heightAnchor.constraint(equalToConstant: 0)
            dynamicTableHeight.priority = .defaultHigh
            phoneTitleTopConstraint = titleTop
            searchRowTopConstraint = rowTop
            padTableHeightConstraint = dynamicTableHeight

            modeLayoutConstraints = [
                padDismissBackdrop.topAnchor.constraint(equalTo: view.topAnchor),
                padDismissBackdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                padDismissBackdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                padDismissBackdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),

                padPopoverCard.topAnchor.constraint(equalTo: searchRowContainer.bottomAnchor, constant: 8),
                padPopoverCard.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: PixAPLayoutTokens.pageSideInsetPhone),
                padPopoverCard.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -PixAPLayoutTokens.pageSideInsetPhone),
                padPopoverCard.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor, constant: -10),

                tableView.topAnchor.constraint(equalTo: padPopoverCard.contentView.topAnchor, constant: 6),
                tableView.leadingAnchor.constraint(equalTo: padPopoverCard.contentView.leadingAnchor),
                tableView.trailingAnchor.constraint(equalTo: padPopoverCard.contentView.trailingAnchor),
                tableView.bottomAnchor.constraint(equalTo: padPopoverCard.contentView.bottomAnchor, constant: -6),
                dynamicTableHeight,

                titleTop,
                phoneTitleLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: PixAPLayoutTokens.pageSideInsetPhone),
                phoneTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -PixAPLayoutTokens.pageSideInsetPhone),

                rowTop,
                searchRowContainer.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: PixAPLayoutTokens.pageSideInsetPhone),
                searchRowContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -PixAPLayoutTokens.pageSideInsetPhone),
                searchRowContainer.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.searchCapsuleHeight(isPadLayout: false)),
            ]
            NSLayoutConstraint.activate(modeLayoutConstraints)
        }
    }

    func switchLayoutMode(to nextPad: Bool) {
        if isSearching {
            endSearchEditing()
            setSearching(false)
        }
        appliedPadLayout = nextPad
        installModeHierarchy(isPad: nextPad)
        applyLocalizedChromeToViews()
        applyContentInsets()
        waterfall.invalidateLayout()
        collectionView.reloadData()
    }
}
